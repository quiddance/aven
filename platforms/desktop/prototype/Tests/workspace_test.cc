#include "../downloads.h"
#include "../workspace.h"

#include <algorithm>
#include <array>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <iterator>
#include <limits>

extern "C" int32_t aven_core_workspace_get_primary_window_placement(
    AvenCoreWorkspaceHandle,
    double*,
    double*,
    double*,
    double*);
extern "C" int32_t aven_core_workspace_set_primary_window_placement(
    AvenCoreWorkspaceHandle,
    double,
    double,
    double,
    double,
    char**);

namespace {

using aven::desktop::CommandBarRowKind;
using aven::desktop::CommandBarSubmissionKind;
using aven::desktop::NavigationProfileDecision;
using aven::desktop::NavigationShortcut;
using aven::desktop::NavigationShortcutTarget;
using aven::desktop::SpaceAppearance;
using aven::desktop::SpaceGradientStyle;
using aven::desktop::Workspace;
using aven::desktop::WorkspaceAction;
using aven::desktop::WorkspaceRow;
using aven::desktop::WorkspaceRowKind;
using aven::desktop::WorkspaceStatus;

void Check(bool condition, const char* message) {
  if (!condition) {
    std::cerr << message << '\n';
    std::abort();
  }
}

std::optional<WorkspaceRow> Find(const Workspace& workspace,
                                 WorkspaceRowKind kind,
                                 std::string_view id = {}) {
  const auto rows = workspace.rows();
  const auto row = std::find_if(rows.begin(), rows.end(), [&](const auto& row) {
    return row.kind == kind && (id.empty() || row.id == id);
  });
  return row == rows.end() ? std::nullopt : std::optional<WorkspaceRow>(*row);
}

std::string Change(Workspace& workspace,
                   WorkspaceAction action,
                   std::string_view id = {},
                   std::string_view value = {},
                   std::string_view argument = {}) {
  auto result = workspace.Apply(action, id, value, argument);
  Check(static_cast<bool>(result), "Workspace action failed");
  return result.id;
}

std::string Read(const std::filesystem::path& path) {
  std::ifstream file(path);
  return {std::istreambuf_iterator<char>(file),
          std::istreambuf_iterator<char>()};
}

void CheckNativeProfileSearch(const std::filesystem::path& root) {
  using Owner = std::unique_ptr<void, decltype(&aven_core_workspace_close)>;
  using String = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  using Command = std::unique_ptr<void, decltype(&aven_core_command_close)>;
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  struct Row {
    int32_t kind;
    std::string id, title;
    bool selected, enabled;
  };
  const auto path = root / "native-profile-search.json";
  std::string error;
  auto seed = Workspace::Open(path, error);
  Check(seed.has_value(), "Native Search fixture must open");
  const auto home = Find(*seed, WorkspaceRowKind::kSpace).value();
  const auto live = Change(*seed, WorkspaceAction::kAddTab, {},
                           "https://example.test/live", "Retained");
  const auto home_other = Change(*seed, WorkspaceAction::kAddTab, {},
                                 "https://example.test/other", "Other");
  Change(*seed, WorkspaceAction::kSelectTab, live);
  const auto work = Change(*seed, WorkspaceAction::kAddProfile, {}, "Work");
  const auto work_space =
      Change(*seed, WorkspaceAction::kAddSpace, work, "Work");
  const auto unused = Change(*seed, WorkspaceAction::kAddProfile, {}, "Unused");
  Change(*seed, WorkspaceAction::kSelectSpace, home.id);
  seed.reset();
  Owner owner(aven_core_workspace_open(path.string().c_str(), nullptr, nullptr),
              aven_core_workspace_close);
  Check(!!owner, "Native Search owner must open");
  const auto rows = [](void* bar) {
    std::vector<Row> result;
    aven_core_command_visit(
        bar, &result,
        [](void* data, int32_t kind, const char* id, const char* title,
           const char*, const char*, int32_t selected, int32_t enabled) {
          static_cast<std::vector<Row>*>(data)->push_back(
              {kind, id, title, selected != 0, enabled != 0});
        });
    return result;
  };
  const auto submit = [](void* bar, int64_t index = -1, bool split = false) {
    int32_t kind = -1;
    String result(split ? aven_core_command_submit_split(bar, index, 0, &kind)
                        : aven_core_command_submit(bar, index, 0, &kind),
                  aven_core_dispose_string);
    return std::pair(kind, result ? std::string(result.get()) : std::string());
  };
  const auto project =
      [](void* bar, const std::string& profile, const std::string& query,
         const std::vector<std::pair<std::string, std::string>>& values,
         int32_t state = AVEN_NATIVE_SEARCH_READY,
         int32_t allow_suggestions = 1, uint64_t epoch = 1) {
        std::vector<const char*> texts, urls;
        for (const auto& [text, url] : values) {
          texts.push_back(text.c_str());
          urls.push_back(url.c_str());
        }
        return aven_core_command_set_native_search(
            bar, profile.c_str(), query.c_str(),
            texts.empty() ? nullptr : texts.data(),
            urls.empty() ? nullptr : urls.data(),
            static_cast<int32_t>(texts.size()), state, allow_suggestions,
            epoch);
      };
  const auto mirror = [&](const std::string& profile, const char* keyword,
                          int32_t suggestions) {
    char* raw_error = nullptr;
    const auto status = aven_core_workspace_mirror_search_preferences(
        owner.get(), profile.c_str(), keyword, suggestions, &raw_error);
    String failure(raw_error, aven_core_dispose_string);
    Check((status == AVEN_WORKSPACE_OK) == !failure,
          "Mirror refusal must report an owned error");
    return status;
  };
  Command legacy(aven_core_command_open(owner.get(), 0),
                 aven_core_command_close);
  aven_core_command_set_query(legacy.get(), "two words");
  Check(rows(legacy.get())[0].id.empty(),
        "Legacy95 default search keeps an empty machine ID");
  Check(submit(legacy.get()).second == "https://duckduckgo.com/?q=two%20words",
        "An old95 session must retain its exact fallback-engine submission");
  Command native(aven_core_command_open(owner.get(), 0),
                 aven_core_command_close);
  aven_core_command_set_query(native.get(), "two words");
  const std::vector<std::pair<std::string, std::string>> actual{
      {"two words", "https://native.test/?q=two%20words"}};
  Check(project(native.get(), home.profile_id, "two words", actual),
        "Native projection must opt in");
  Check(submit(native.get()).first == AVEN_COMMAND_NONE,
        "Changed projection requires fresh row publication");
  Check(rows(native.get())[0].id == AVEN_COMMAND_NATIVE_SEARCH_ID,
        "Opted-in default search exposes the language-independent machine ID");
  Check(rows(native.get())[0].enabled &&
            submit(native.get()).second == actual[0].second,
        "Existing regular submit must consume the actual native URL");
  Check(project(native.get(), home.profile_id, "two words", actual) &&
            submit(native.get()).second == actual[0].second,
        "Identical projection must preserve selection and shown revision");
  Command direct(aven_core_command_open(owner.get(), 0),
                 aven_core_command_close);
  aven_core_command_set_query(direct.get(), "https://direct.test/exact");
  Check(
      project(direct.get(), home.profile_id, "https://direct.test/exact", {}) &&
          rows(direct.get())[0].id.empty(),
      "Native opt-in does not mark direct URL navigation as a default search");
  direct.reset();
  const auto before_invalid = Read(path);
  const char bad_utf8[] = {char(0xff), 0};
  const char* bad_text[] = {bad_utf8};
  const char* one_url[] = {"https://native.test/"};
  Check(!aven_core_command_set_native_search(
            native.get(), home.profile_id.c_str(), "two words", bad_text,
            one_url, 1, AVEN_NATIVE_SEARCH_READY, 1, 1),
        "Malformed UTF-8 projection text must refuse unchanged");
  for (const auto& values : {std::vector<std::pair<std::string, std::string>>{
                                 {"unknown", "https://native.test/"}},
                             {{"two words", "https://native.test/a"},
                              {"two words", "https://native.test/b"}},
                             {{"two words", "https://user:pass@native.test/"}},
                             {{"two words", "file:///tmp/no"}},
                             {{"two words", "javascript:bad"}}}) {
    Check(!project(native.get(), home.profile_id, "two words", values),
          "Invalid native batch must refuse unchanged");
  }
  Check(!project(native.get(), work, "two words", actual) &&
            !project(native.get(), home.profile_id, "stale query", actual) &&
            !project(native.get(), home.profile_id, "two words", actual, 7) &&
            Read(path) == before_invalid &&
            submit(native.get()).second == actual[0].second,
        "Wrong profile/query/state must leave admitted projection and durable "
        "data unchanged");
  Check(project(native.get(), home.profile_id, "two words", {},
                AVEN_NATIVE_SEARCH_LOADING) &&
            !rows(native.get())[0].enabled &&
            submit(native.get()).first == AVEN_COMMAND_NONE,
        "Loading native search must not silently use fallback");
  Check(project(native.get(), home.profile_id, "two words", {},
                AVEN_NATIVE_SEARCH_UNAVAILABLE) &&
            !rows(native.get())[0].enabled,
        "Unavailable native search must remain disabled");
  aven_core_command_set_query(native.get(), "new query");
  Check(!rows(native.get())[0].enabled &&
            submit(native.get()).first == AVEN_COMMAND_NONE,
        "Editing must clear stale projection while keeping native opt-in");
  Check(project(native.get(), home.profile_id, "new query",
                {{"new query", "https://native.test/new"}}),
        "Current query must receive a fresh native destination");

  Child child(aven_core_regular_window_open(owner.get(), nullptr),
              aven_core_regular_window_close);
  Check(!!child, "Profile-bound Search needs an actual child");
  Check(aven_core_workspace_set_website_profile(owner.get(), "duckduckgo.com",
                                                work.c_str(),
                                                nullptr) == AVEN_WORKSPACE_OK,
        "Fallback-domain profile rule must save");
  for (const bool split : {false, true}) {
    Command bar(split ? aven_core_command_open_split(owner.get())
                      : aven_core_regular_window_command_open(child.get(), 0),
                aven_core_command_close);
    aven_core_command_set_query(bar.get(), "bound query");
    Check(!rows(bar.get())[0].enabled,
          "Existing child/split fallback-domain rule must refuse");
    Check(project(bar.get(), home.profile_id, "bound query",
                  {{"bound query", "https://allowed-native.test/query"}}) &&
              rows(bar.get())[0].enabled,
          "Native URL admission must not inherit fallback-domain refusal");
    if (!split) {
      Check(submit(bar.get()).second == "https://allowed-native.test/query",
            "Child must submit actual allowed URL");
    } else {
      const auto saved = Read(path);
      const auto backup = root / "native-search-backup.json";
      std::filesystem::rename(path, backup);
      std::filesystem::create_directory(path);
      Check(submit(bar.get(), -1, true).first == AVEN_SPLIT_COMMAND_NONE &&
                Read(backup) == saved,
            "Native split save refusal must preserve durable state");
      std::filesystem::remove(path);
      std::filesystem::rename(backup, path);
      rows(bar.get());
      const auto committed = submit(bar.get(), -1, true);
      Check(committed.first == AVEN_SPLIT_COMMAND_COMMITTED &&
                !committed.second.empty(),
            "Existing split transaction must retry and commit the actual "
            "native URL");
      int32_t status = -1;
      String closed(aven_core_workspace_apply(
                        owner.get(), AVEN_WORKSPACE_CLOSE_TAB,
                        committed.second.c_str(), "", "", &status, nullptr),
                    aven_core_dispose_string);
      String selected(
          aven_core_workspace_apply(owner.get(), AVEN_WORKSPACE_SELECT_TAB,
                                    live.c_str(), "", "", &status, nullptr),
          aven_core_dispose_string);
      Check(status == AVEN_WORKSPACE_OK,
            "Split fixture must retain its original live anchor");
    }
  }
  Check(aven_core_workspace_set_website_profile(owner.get(), "duckduckgo.com",
                                                nullptr,
                                                nullptr) == AVEN_WORKSPACE_OK &&
            aven_core_workspace_set_website_profile(
                owner.get(), "denied-native.test", work.c_str(), nullptr) ==
                AVEN_WORKSPACE_OK,
        "Reverse-domain rules must save");
  for (int mode = 0; mode < 3; ++mode) {
    Command bar(mode == 0 ? aven_core_command_open(owner.get(), 0)
                : mode == 1
                    ? aven_core_regular_window_command_open(child.get(), 0)
                    : aven_core_command_open_split(owner.get()),
                aven_core_command_close);
    aven_core_command_set_query(bar.get(), "reverse query");
    Check(rows(bar.get())[0].enabled,
          "Unbound fallback URL should initially be available");
    Check(project(bar.get(), home.profile_id, "reverse query",
                  {{"reverse query", "https://denied-native.test/query"}}),
          "Syntactically valid native URL belongs in projection even if owner "
          "policy denies it");
    const auto visible = rows(bar.get());
    Check(
        visible[0].enabled == (mode == 0),
        "Existing primary versus child/split profile policy must be preserved");
    if (mode != 0)
      Check(submit(bar.get(), -1, mode == 2).first == 0,
            "Denied actual native URL must never submit");
  }

  struct Request {
    std::string token, profile, query;
  };
  const auto begin = [](void* bar) {
    char* raw_profile = nullptr;
    char* raw_query = nullptr;
    String token(
        aven_core_command_begin_suggestions(bar, &raw_profile, &raw_query),
        aven_core_dispose_string);
    String profile(raw_profile, aven_core_dispose_string),
        query(raw_query, aven_core_dispose_string);
    return Request{token ? token.get() : "", profile ? profile.get() : "",
                   query ? query.get() : ""};
  };
  const auto finish = [](void* bar, const Request& request,
                         const char* endpoint, std::string_view body) {
    return aven_core_command_finish_suggestions(
        bar, request.token.c_str(), request.profile.c_str(), endpoint,
        reinterpret_cast<const uint8_t*>(body.data()), body.size(), 1);
  };
  Command suggestion(aven_core_command_open(owner.get(), 0),
                     aven_core_command_close);
  aven_core_command_set_query(suggestion.get(), "native query");
  Check(project(suggestion.get(), home.profile_id, "native query",
                {{"native query", "https://native.test/base"}}),
        "Suggestion session must opt into native URL consumption");
  auto request = begin(suggestion.get());
  Check(request.profile == home.profile_id && request.query == "native query" &&
            !request.token.empty(),
        "Suggestion request must own exact profile/query/token");
  auto wrong = request;
  wrong.profile = work;
  constexpr auto* response =
      "[\"native query\",[\"different text\",\"different text\",\"another "
      "text\"]]";
  Check(!project(suggestion.get(), home.profile_id, "native query",
                 {{"unknown", "https://native.test/base"}},
                 AVEN_NATIVE_SEARCH_READY, 1, 2),
        "Refused new epoch must not retire a still-current lookup");
  Check(
      !finish(suggestion.get(), wrong, "https://suggest.test/", response) &&
          !finish(suggestion.get(), request, "http://suggest.test/",
                  response) &&
          finish(suggestion.get(), request, "https://suggest.test/",
                 response) &&
          !finish(suggestion.get(), request, "https://suggest.test/", response),
      "Only one matching HTTPS suggestion completion may publish");
  const auto pending_rows = rows(suggestion.get());
  Check(pending_rows.size() == 3 &&
            pending_rows[1].kind == AVEN_COMMAND_SUGGESTION &&
            !pending_rows[1].enabled,
        "Core must parse/deduplicate suggestion text without using fallback "
        "destinations");
  Check(!project(suggestion.get(), home.profile_id, "native query",
                 {{"native query", "https://native.test/base"}}),
        "Ready batch must include actual Core suggestion texts");
  const std::vector<std::pair<std::string, std::string>> suggestions{
      {"native query", "https://native.test/base"},
      {"different text", "https://custom.test/different"},
      {"another text", "https://custom.test/another"}};
  Check(
      project(suggestion.get(), home.profile_id, "native query", suggestions) &&
          rows(suggestion.get())[1].enabled &&
          submit(suggestion.get(), 1).second == "https://custom.test/different",
      "Selected suggestion must consume its own native URL, not the field "
      "query's URL");
  request = begin(suggestion.get());
  Check(
      project(suggestion.get(), home.profile_id, "native query",
              {{"native query", "https://native.test/base"}},
              AVEN_NATIVE_SEARCH_READY, 1, 2) &&
          !finish(suggestion.get(), request, "https://suggest.test/", response),
      "Different engine endpoint epoch must retire a pending lookup even with "
      "unchanged URL/Boolean");
  request = begin(suggestion.get());
  Check(finish(suggestion.get(), request, "https://new-suggest.test/",
               response) &&
            project(suggestion.get(), home.profile_id, "native query",
                    {{"native query", "https://native.test/base"}},
                    AVEN_NATIVE_SEARCH_READY, 1, 3) &&
            rows(suggestion.get()).size() == 1,
        "A new engine epoch must discard finished suggestions from the old "
        "endpoint");
  Check(!project(suggestion.get(), home.profile_id, "native query",
                 {{"native query", "https://native.test/base"}},
                 AVEN_NATIVE_SEARCH_READY, 1, 2),
        "Late lower engine epoch must refuse");
  request = begin(suggestion.get());
  aven_core_command_set_query(suggestion.get(), "changed query");
  aven_core_command_set_query(suggestion.get(), "native query");
  Check(!finish(suggestion.get(), request, "https://suggest.test/", response),
        "Query ABA must reject old suggestions");
  Check(project(suggestion.get(), home.profile_id, "native query",
                {{"native query", "https://native.test/base"}},
                AVEN_NATIVE_SEARCH_READY, 1, 3),
        "New query needs a new native destination");
  request = begin(suggestion.get());
  Check(
      mirror(home.profile_id, "custom.engine", 0) == AVEN_WORKSPACE_OK &&
          !finish(suggestion.get(), request, "https://suggest.test/", response),
      "Changed shared profile revision must reject its old suggestion request");
  Check(project(suggestion.get(), home.profile_id, "native query",
                {{"native query", "https://native.test/base"}},
                AVEN_NATIVE_SEARCH_READY, 0, 4) &&
            begin(suggestion.get()).token.empty(),
        "Actual native opt-out must prevent requests");
  const auto before_mirror_failure = Read(path);
  const auto backup = root / "native-mirror-backup.json";
  std::filesystem::rename(path, backup);
  std::filesystem::create_directory(path);
  Check(project(suggestion.get(), home.profile_id, "native query",
                {{"native query", "https://native.test/base"}},
                AVEN_NATIVE_SEARCH_READY, 1, 5) &&
            mirror(home.profile_id, "bing.com", 1) != AVEN_WORKSPACE_OK &&
            Read(backup) == before_mirror_failure,
        "Failed mirror save must preserve Workspace without claiming native "
        "rollback");
  request = begin(suggestion.get());
  Check(!request.token.empty() && finish(suggestion.get(), request,
                                         "https://suggest.test/", response),
        "Actual native enable must supply suggestions even while saved mirror "
        "remains false");
  std::filesystem::remove(path);
  std::filesystem::rename(backup, path);
  Check(mirror(home.profile_id, "bing.com", 1) == AVEN_WORKSPACE_OK,
        "Fresh effective readback must be retryable after mirror save refusal");
  Check(project(suggestion.get(), home.profile_id, "native query", {},
                AVEN_NATIVE_SEARCH_UNAVAILABLE, 0, 6) &&
            begin(suggestion.get()).token.empty(),
        "Native off must override a stale true Workspace mirror");
  auto no_change = Read(path);
  Check(
      mirror("00000000-0000-0000-0000-000000000000", "google.com", 1) ==
              AVEN_WORKSPACE_INVALID &&
          mirror(home.profile_id, "google.com", 2) == AVEN_WORKSPACE_INVALID &&
          Read(path) == no_change,
      "Invalid mirror profile/Boolean must not mutate saved state");

  Command unicode_bar(aven_core_command_open(owner.get(), 0),
                      aven_core_command_close);
  const std::string unicode_query = "caf\xC3\xA9 query";
  aven_core_command_set_query(unicode_bar.get(), unicode_query.c_str());
  Check(
      project(unicode_bar.get(), home.profile_id, unicode_query,
              {{unicode_query, "https://native.test/?q=caf%C3%A9%20query"}}) &&
          rows(unicode_bar.get())[0].enabled &&
          submit(unicode_bar.get()).second ==
              "https://native.test/?q=caf%C3%A9%20query",
      "Projection must preserve valid UTF-8 query identity");
  char* alias = nullptr;
  String refused_alias(
      aven_core_command_begin_suggestions(unicode_bar.get(), &alias, &alias),
      aven_core_dispose_string);
  Check(!refused_alias && alias == nullptr,
        "Suggestion string outputs must not alias");
  unicode_bar.reset();
  Command context_bar(aven_core_command_open(owner.get(), 0),
                      aven_core_command_close);
  aven_core_command_set_query(context_bar.get(), "context query");
  Check(project(context_bar.get(), home.profile_id, "context query",
                {{"context query", "https://native.test/context"}}),
        "Current context allowance must be admitted");
  int32_t action_status = -1;
  String switched(aven_core_workspace_apply(
                      owner.get(), AVEN_WORKSPACE_SELECT_TAB,
                      home_other.c_str(), "", "", &action_status, nullptr),
                  aven_core_dispose_string);
  Check(action_status == AVEN_WORKSPACE_OK &&
            begin(context_bar.get()).token.empty(),
        "Same-profile context change must block requests until a fresh exact "
        "projection");
  Check(project(context_bar.get(), home.profile_id, "context query",
                {{"context query", "https://native.test/context"}}) &&
            !begin(context_bar.get()).token.empty(),
        "Fresh context readback restores allowance");
  switched.reset(
      aven_core_workspace_apply(owner.get(), AVEN_WORKSPACE_SELECT_TAB,
                                live.c_str(), "", "", &action_status, nullptr));
  using Private = std::unique_ptr<AvenCorePrivateWindow,
                                  decltype(&aven_core_private_window_close)>;
  Private privacy(
      aven_core_private_window_open(owner.get(), child.get(), nullptr, nullptr),
      aven_core_private_window_close);
  std::string private_profile;
  aven_core_private_window_visit(
      privacy.get(), &private_profile,
      [](void* context, int32_t kind, const char*, const char*,
         const char* profile, const char*, const char*, const char*,
         uint32_t flags) {
        if (kind == AVEN_WORKSPACE_SPACE && (flags & AVEN_WORKSPACE_SELECTED))
          *static_cast<std::string*>(context) = profile;
      });
  Command private_bar(aven_core_private_window_command_open(privacy.get(), 0),
                      aven_core_command_close);
  aven_core_command_set_query(private_bar.get(), "private query");
  Check(!private_profile.empty() &&
            project(private_bar.get(), private_profile, "private query",
                    {{"private query", "https://private-native.test/query"}}) &&
            begin(private_bar.get()).token.empty(),
        "Private opt-out must override any native allowance");
  Check(rows(private_bar.get())[0].enabled &&
            submit(private_bar.get()).second ==
                "https://private-native.test/query",
        "Private search consumes only its exact enrolled native projection");
  private_bar.reset();
  privacy.reset();
  context_bar.reset();
  Command history_bar(aven_core_command_open(owner.get(), 0),
                      aven_core_command_close);
  aven_core_command_set_query(history_bar.get(), "history query");
  const std::vector<std::pair<std::string, std::string>> history_projection{
      {"history query", "https://native.test/history"}};
  Check(project(history_bar.get(), home.profile_id, "history query",
                history_projection),
        "History command projection must admit");
  char* history_profile_raw = nullptr;
  char* history_query_raw = nullptr;
  String history_token(
      aven_core_command_begin_history(history_bar.get(), &history_profile_raw,
                                      &history_query_raw),
      aven_core_dispose_string);
  String history_profile(history_profile_raw, aven_core_dispose_string),
      history_query(history_query_raw, aven_core_dispose_string);
  const char* history_urls[] = {"https://history.test/exact"};
  const char* history_titles[] = {"History query"};
  const double visits[] = {100};
  Check(history_token &&
            aven_core_command_finish_history(
                history_bar.get(), history_token.get(), history_profile.get(),
                history_urls, history_titles, visits, 1),
        "History response must enter existing Core policy");
  Check(rows(history_bar.get()).size() == 2,
        "History row must remain alongside native search");
  aven_core_command_move_selection(history_bar.get(), 1);
  Check(
      project(history_bar.get(), home.profile_id, "history query",
              history_projection) &&
          submit(history_bar.get()).second == history_urls[0],
      "Unchanged projection must retain history selection and shown snapshot");
  history_bar.reset();
  int32_t provider_status = -1;
  String custom_provider(
      aven_core_workspace_add_search_provider(
          owner.get(), home.profile_id.c_str(), "Docs",
          "https://provider.test/?q=%s", &provider_status, nullptr),
      aven_core_dispose_string);
  Command provider_bar(aven_core_command_open(owner.get(), 0),
                       aven_core_command_close);
  aven_core_command_set_query(provider_bar.get(), "Docs");
  Check(custom_provider && project(provider_bar.get(), home.profile_id, "Docs",
                                   {{"Docs", "https://native.test/docs"}}),
        "Native default projection must coexist with actual custom providers");
  Check(rows(provider_bar.get())[0].kind == AVEN_COMMAND_PROVIDER &&
            rows(provider_bar.get())[0].id != AVEN_COMMAND_NATIVE_SEARCH_ID,
        "Custom provider rows retain their UUID identity");
  String provider_entered(
      aven_core_command_submit(provider_bar.get(), 0, 1, &provider_status),
      aven_core_dispose_string);
  Check(provider_status == AVEN_COMMAND_USE_PROVIDER && provider_entered,
        "Provider entry keeps its legacy semantics");
  aven_core_command_set_query(provider_bar.get(), "two words");
  Check(project(provider_bar.get(), home.profile_id, "two words", {}) &&
            begin(provider_bar.get()).token.empty(),
        "Provider mode consumes no default-engine projections or suggestion "
        "requests");
  Check(rows(provider_bar.get())[0].id.empty(),
        "Custom provider navigation never claims native-default identity");
  Check(submit(provider_bar.get()).second ==
            "https://provider.test/?q=two%20words",
        "Core preserves custom provider query encoding");
  provider_bar.reset();
  int32_t status = -1;
  Check(aven_core_regular_window_select(
            child.get(), AVEN_WORKSPACE_SELECT_SPACE, work_space.c_str(),
            nullptr) == AVEN_WORKSPACE_OK,
        "Management setup must use the child's actual current selection");
  const auto before_management = Read(path);
  String refused_management(aven_core_workspace_open_profile_search_settings(
                                owner.get(), child.get(), home.id.c_str(),
                                nullptr, unused.c_str(), &status, nullptr),
                            aven_core_dispose_string);
  Check(!refused_management && status == AVEN_WORKSPACE_INVALID &&
            Read(path) == before_management,
        "Management must refuse stale owner selection without changing durable "
        "state");
  const auto management_backup = root / "native-management-backup.json";
  std::filesystem::rename(path, management_backup);
  std::filesystem::create_directory(path);
  refused_management.reset(aven_core_workspace_open_profile_search_settings(
      owner.get(), child.get(), work_space.c_str(), nullptr, unused.c_str(),
      &status, nullptr));
  Check(!refused_management && status != AVEN_WORKSPACE_OK &&
            Read(management_backup) == before_management,
        "Management save refusal must preserve both old state and selection");
  std::filesystem::remove(path);
  std::filesystem::rename(management_backup, path);
  String managed(aven_core_workspace_open_profile_search_settings(
                     owner.get(), child.get(), work_space.c_str(), nullptr,
                     unused.c_str(), &status, nullptr),
                 aven_core_dispose_string);
  Check(managed && status == AVEN_WORKSPACE_OK,
        "Fixed management action must save in the child-selected profile");
  std::string managed_space;
  aven_core_regular_window_visit(
      child.get(), &managed_space,
      [](void* context, int32_t kind, const char* id, const char*, const char*,
         const char*, const char*, const char*, uint32_t flags) {
        if (kind == AVEN_WORKSPACE_SPACE && (flags & AVEN_WORKSPACE_SELECTED))
          *static_cast<std::string*>(context) = id;
      });
  Check(aven_core_regular_window_apply(
            child.get(), AVEN_WORKSPACE_ADD_TAB, managed_space.c_str(),
            "chrome://settings/searchEngines", "", unused.c_str(), &status,
            nullptr) == nullptr &&
            status == AVEN_WORKSPACE_UNSUPPORTED,
        "Management action must not widen general internal URL admission");
  legacy.reset();
  native.reset();
  suggestion.reset();
  child.reset();
  owner.reset();
  auto restored = Workspace::Open(path, error);
  Check(
      restored && Find(*restored, WorkspaceRowKind::kSpace)->id == home.id &&
          Find(*restored, WorkspaceRowKind::kTab, managed.get())->profile_id ==
              unused,
      "Management must persist its exact profile while primary selection is "
      "preserved");
}

void CheckSearchProviderSettings(const std::filesystem::path& root) {
  using Owner = std::unique_ptr<void, decltype(&aven_core_workspace_close)>;
  using String = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  using Private = std::unique_ptr<AvenCorePrivateWindow,
                                  decltype(&aven_core_private_window_close)>;
  using Command = std::unique_ptr<void, decltype(&aven_core_command_close)>;
  using Providers = std::vector<std::array<std::string, 3>>;
  constexpr auto* absent = "00000000-0000-0000-0000-000000000000";
  constexpr auto* name = "Caf\xC3\xA9 Docs";
  const auto path = root / "search-provider-settings.json";
  std::string error;
  auto seed = Workspace::Open(path, error);
  Check(seed.has_value(), "Search provider Workspace must open");
  const auto home = Find(*seed, WorkspaceRowKind::kSpace).value();
  Change(*seed, WorkspaceAction::kAddTab, {}, "https://example.com/live",
         "Retained page");
  const auto work = Change(*seed, WorkspaceAction::kAddProfile, {}, "Work");
  const auto work_space =
      Change(*seed, WorkspaceAction::kAddSpace, work, "Work");
  Change(*seed, WorkspaceAction::kSelectSpace, home.id);
  seed.reset();
  const auto encoded = path.u8string();
  const auto open = [&] {
    return Owner(
        aven_core_workspace_open(reinterpret_cast<const char*>(encoded.c_str()),
                                 nullptr, nullptr),
        aven_core_workspace_close);
  };
  auto owner = open();
  Child child(aven_core_regular_window_open(owner.get(), nullptr),
              aven_core_regular_window_close);
  Check(owner && child &&
            aven_core_regular_window_select(
                child.get(), AVEN_WORKSPACE_SELECT_SPACE, work_space.c_str(),
                nullptr) == AVEN_WORKSPACE_OK,
        "Child must independently select the Work profile");
  Private old_private(
      aven_core_private_window_open(owner.get(), child.get(), nullptr, nullptr),
      aven_core_private_window_close);
  Check(static_cast<bool>(old_private), "Private source snapshot must open");
  const auto rows = [&](const char* profile) {
    Providers result;
    const auto status = aven_core_workspace_visit_search_providers(
        owner.get(), profile, &result,
        [](void* context, const char* id, const char* name, const char* url) {
          static_cast<Providers*>(context)->push_back({id, name, url});
        });
    return std::pair(status, result);
  };
  const auto validate = [&](const char* profile, const char* title,
                            const char* url) {
    std::array<int32_t, 3> result{AVEN_WORKSPACE_INVALID, -1, -1};
    result[0] = aven_core_workspace_validate_search_provider(
        owner.get(), profile, title, url, &result[1], &result[2]);
    return result;
  };
  const auto add = [&](const char* profile, const char* title,
                       const char* url) {
    int32_t status = -1;
    char* raw_error = nullptr;
    const String id(aven_core_workspace_add_search_provider(
                        owner.get(), profile, title, url, &status, &raw_error),
                    aven_core_dispose_string);
    const String message(raw_error, aven_core_dispose_string);
    Check((status == AVEN_WORKSPACE_OK) == (id && !message),
          "Add returns an owned UUID only after a successful save");
    return std::pair(status, id ? std::string(id.get()) : std::string());
  };
  const auto remove = [&](const char* profile, const char* id) {
    char* raw_error = nullptr;
    const auto status = aven_core_workspace_remove_search_provider(
        owner.get(), profile, id, &raw_error);
    const String message(raw_error, aven_core_dispose_string);
    Check((status == AVEN_WORKSPACE_OK) == !message,
          "Remove returns a status with an owned error on refusal");
    return status;
  };
  const auto browser_rows = [&] {
    std::vector<std::array<std::string, 8>> result;
    aven_core_workspace_visit(
        owner.get(), &result,
        [](void* context, int32_t kind, const char* id, const char* container,
           const char* profile, const char* title, const char* url,
           const char* icon, uint32_t flags) {
          static_cast<decltype(result)*>(context)->push_back(
              {std::to_string(kind), id, container, profile, title, url, icon,
               std::to_string(flags)});
        });
    return result;
  };
  const auto selected = browser_rows();
  const auto initial = Read(path);
  const auto [list_status, providers] = rows(work.c_str());
  Check(list_status == AVEN_WORKSPACE_OK && providers.empty() &&
            rows(absent).first == AVEN_WORKSPACE_INVALID &&
            rows(nullptr).first == AVEN_WORKSPACE_INVALID &&
            aven_core_workspace_visit_search_providers(
                owner.get(), work.c_str(), nullptr, nullptr) ==
                AVEN_WORKSPACE_INVALID,
        "An empty provider list must differ from an invalid snapshot");
  Check(validate(work.c_str(), "", "") ==
                std::array<int32_t, 3>{AVEN_WORKSPACE_OK, 0, 0} &&
            validate(work.c_str(), name, "https://example.org/?q=%s") ==
                std::array<int32_t, 3>{AVEN_WORKSPACE_OK, 1, 0} &&
            validate(absent, name, "https://example.org/?q=%s") ==
                std::array<int32_t, 3>{AVEN_WORKSPACE_INVALID, -1, -1} &&
            Read(path) == initial,
        "Live draft validation must not save and must qualify the profile");
  int32_t aliased = 17;
  Check(aven_core_workspace_validate_search_provider(
            owner.get(), work.c_str(), name, "https://example.org/?q=%s",
            &aliased, &aliased) == AVEN_WORKSPACE_INVALID &&
            aliased == 17,
        "Aliased output pointers must be rejected without writes");
  for (const auto* url :
       {"", "file:///tmp/{query}", "javascript:alert('{query}')",
        "https://example.org/", "https://{query}.example.org/",
        "https://user:pass@example.org/?q={query}", "\xFF"}) {
    Check(add(work.c_str(), name, url).first == AVEN_WORKSPACE_INVALID,
          "Unsafe or malformed query templates must not save");
  }
  Check(add(work.c_str(), "  ", "https://example.org/?q=%s").first ==
                AVEN_WORKSPACE_INVALID &&
            add(work.c_str(), "\xFF", "https://example.org/?q=%s").first ==
                AVEN_WORKSPACE_INVALID &&
            add(absent, name, "https://example.org/?q=%s").first ==
                AVEN_WORKSPACE_INVALID &&
            Read(path) == initial,
        "Invalid names, UTF-8 and stale profile UUIDs must not mutate");
  const auto [status, id] =
      add(work.c_str(), "  Caf\xC3\xA9 Docs  ",
          "  https://example.org/docs?q=%s&source=aven  ");
  const Providers saved{
      {id, name, "https://example.org/docs?q={query}&source=aven"}};
  Check(status == AVEN_WORKSPACE_OK && id.size() == 36 &&
            rows(work.c_str()).second == saved &&
            rows(home.profile_id.c_str()).second.empty(),
        "Add must return its saved UUID and canonical template in one profile");
  const auto after_add = Read(path);
  Check(
      validate(work.c_str(), " CAFE DOCS ", "invalid") ==
              std::array<int32_t, 3>{AVEN_WORKSPACE_OK, 0, 1} &&
          add(work.c_str(), "CAFE DOCS", "https://elsewhere.org/?q=%s").first ==
              AVEN_WORKSPACE_INVALID &&
          remove(home.profile_id.c_str(), id.c_str()) ==
              AVEN_WORKSPACE_INVALID &&
          remove(work.c_str(), absent) == AVEN_WORKSPACE_INVALID &&
          remove(work.c_str(), "not-a-uuid") == AVEN_WORKSPACE_INVALID &&
          Read(path) == after_add,
      "Duplicate precedence and stale/mismatched IDs must preserve saved "
      "bytes");
  const auto personal =
      add(home.profile_id.c_str(), name, "https://personal.example/?q=%s");
  Check(personal.first == AVEN_WORKSPACE_OK && personal.second != id &&
            rows(work.c_str()).second == saved,
        "The same provider name is independent in another profile");
  struct Reentry {
    AvenCoreWorkspaceHandle owner;
    const char* profile;
    size_t count = 0;
  } reentry{owner.get(), work.c_str()};
  Check(aven_core_workspace_visit_search_providers(
            owner.get(), work.c_str(), &reentry,
            [](void* context, const char* id, const char*, const char*) {
              auto& state = *static_cast<Reentry*>(context);
              ++state.count;
              Check(aven_core_workspace_remove_search_provider(
                        state.owner, state.profile, id, nullptr) ==
                            AVEN_WORKSPACE_INVALID &&
                        aven_core_workspace_visit_search_providers(
                            state.owner, state.profile, nullptr,
                            [](void*, const char*, const char*, const char*) {
                              Check(false,
                                    "Nested provider snapshot must refuse");
                            }) == AVEN_WORKSPACE_INVALID,
                    "Provider visitation must reject reentrant mutation/read");
              int32_t add_status = -1;
              const String nested_id(
                  aven_core_workspace_add_search_provider(
                      state.owner, state.profile, "Nested",
                      "https://x.org/?q=%s", &add_status, nullptr),
                  aven_core_dispose_string);
              Check(!nested_id && add_status == AVEN_WORKSPACE_INVALID,
                    "Provider visitation must reject a reentrant add");
              int32_t can_add = 8, duplicate = 9;
              Check(
                  aven_core_workspace_validate_search_provider(
                      state.owner, state.profile, "New", "https://x.org/?q=%s",
                      &can_add, &duplicate) == AVEN_WORKSPACE_INVALID &&
                      can_add == 8 && duplicate == 9,
                  "Refused nested validation must leave outputs untouched");
            }) == AVEN_WORKSPACE_OK &&
            reentry.count == 1,
        "Provider snapshots must visit the unchanged ordered list");
  const auto before_failure = Read(path);
  const auto backup = root / "search-provider-settings-backup.json";
  std::filesystem::rename(path, backup);
  std::filesystem::create_directory(path);
  Check(add(work.c_str(), "Retry", "https://retry.example/?q=%s").first ==
                AVEN_WORKSPACE_INVALID &&
            remove(work.c_str(), id.c_str()) == AVEN_WORKSPACE_INVALID &&
            rows(work.c_str()).second == saved &&
            Read(backup) == before_failure,
        "Failed add/removal must not publish changes or replace saved data");
  std::filesystem::remove(path);
  std::filesystem::rename(backup, path);
  const auto retry = add(work.c_str(), "Retry", "https://retry.example/?q=%s");
  Check(retry.first == AVEN_WORKSPACE_OK &&
            rows(work.c_str()).second.size() == 2 &&
            rows(work.c_str()).second.back()[0] == retry.second &&
            remove(work.c_str(), retry.second.c_str()) == AVEN_WORKSPACE_OK &&
            remove(work.c_str(), retry.second.c_str()) ==
                AVEN_WORKSPACE_INVALID &&
            rows(work.c_str()).second == saved,
        "A later retry must save once, retain order and reject a retired UUID");
  const auto provider_titles = [](AvenCoreCommandBarHandle command) {
    std::vector<std::string> result;
    aven_core_command_set_query(command, "docs");
    aven_core_command_visit(
        command, &result,
        [](void* context, int32_t kind, const char*, const char* title,
           const char*, const char*, int32_t, int32_t) {
          if (kind == AVEN_COMMAND_PROVIDER)
            static_cast<std::vector<std::string>*>(context)->push_back(title);
        });
    return result;
  };
  Command old_command(
      aven_core_private_window_command_open(old_private.get(), 0),
      aven_core_command_close);
  Command child_command(aven_core_regular_window_command_open(child.get(), 0),
                        aven_core_command_close);
  Check(old_command && child_command &&
            provider_titles(old_command.get()).empty() &&
            provider_titles(child_command.get()) ==
                std::vector<std::string>{name},
        "Regular child reads current profile providers; private keeps its "
        "snapshot");
  int32_t kind = -1;
  String activate(aven_core_command_submit(child_command.get(), 0, 1, &kind),
                  aven_core_dispose_string);
  Check(kind == AVEN_COMMAND_USE_PROVIDER && activate &&
            std::string_view(activate.get()) == name,
        "The child command must activate the actual added provider");
  aven_core_command_set_query(child_command.get(), "caf\xC3\xA9 & tabs");
  aven_core_command_visit(child_command.get(), nullptr,
                          [](void*, int32_t, const char*, const char*,
                             const char*, const char*, int32_t, int32_t) {});
  String destination(aven_core_command_submit(child_command.get(), 0, 0, &kind),
                     aven_core_dispose_string);
  Check(kind == AVEN_COMMAND_NAVIGATE && destination &&
            std::string(destination.get()) ==
                "https://example.org/docs?q=caf%C3%A9%20%26%20tabs&source=aven",
        "The unchanged command consumer must encode the complete query");
  old_command.reset();
  old_private.reset();
  Private fresh_private(
      aven_core_private_window_open(owner.get(), child.get(), nullptr, nullptr),
      aven_core_private_window_close);
  Command fresh_command(
      aven_core_private_window_command_open(fresh_private.get(), 0),
      aven_core_command_close);
  Check(fresh_private && fresh_command &&
            provider_titles(fresh_command.get()) ==
                std::vector<std::string>{name},
        "A fresh private session inherits the saved source definitions");
  char* child_space = nullptr;
  char* child_tab = nullptr;
  Check(browser_rows() == selected &&
            aven_core_regular_window_selection(child.get(), &child_space,
                                               &child_tab) == AVEN_WORKSPACE_OK,
        "Provider mutations must preserve original primary rows and child "
        "selection");
  const String selected_space(child_space, aven_core_dispose_string);
  const String selected_tab(child_tab, aven_core_dispose_string);
  Check(selected_space && selected_space.get() == work_space && !selected_tab,
        "Independent child Work selection must stay unchanged");
  fresh_command.reset();
  fresh_private.reset();
  child_command.reset();
  child.reset();
  owner.reset();
  owner = open();
  Check(owner && rows(work.c_str()).second == saved &&
            rows(home.profile_id.c_str()).second.size() == 1 &&
            remove(work.c_str(), id.c_str()) == AVEN_WORKSPACE_OK &&
            rows(work.c_str()).second.empty() &&
            rows(home.profile_id.c_str()).second[0][0] == personal.second,
        "Reopen and exact removal must preserve another profile's providers");
}

void CheckCommandProvider(const std::filesystem::path& root) {
  const auto path = root / "provider.json";
  std::ofstream(path) << R"json({
    "version": 1,
    "profiles": [{
      "id": "A0000000-0000-0000-0000-000000000001", "name": "Personal",
      "preferences": {"searchProviders": [{
        "id": "A0000000-0000-0000-0000-000000000002", "name": "Aven docs",
        "queryURL": "https://example.org/docs?q={query}"
      }]}
    }],
    "spaces": [{
      "id": "A0000000-0000-0000-0000-000000000003", "name": "Personal",
      "symbol": "house.fill", "profileID": "A0000000-0000-0000-0000-000000000001",
      "tabs": []
    }],
    "selectedSpaceID": "A0000000-0000-0000-0000-000000000003"
  })json";
  std::string error;
  const auto workspace = Workspace::Open(path, error);
  Check(workspace.has_value(), "Workspace with provider did not open");
  auto command = workspace->NewCommandBar(false);
  command.SetQuery("DOCS");
  const auto provider_pending = command.BeginHistory();
  const auto results = command.rows();
  Check(results.size() == 2 &&
            results[0].kind == CommandBarRowKind::kProvider &&
            results[0].selected && results[0].enabled &&
            results[0].title == "Aven docs" &&
            results[1].kind == CommandBarRowKind::kNavigation,
        "Matching provider must precede the ordinary navigation result");
  command.MoveSelection(1);
  Check(command.Submit(std::nullopt, true).kind ==
                CommandBarSubmissionKind::kNone &&
            command.provider_name().empty(),
        "Provider-only Tab must skip the ordinary navigation result");
  command.MoveSelection(-1);
  const auto activate = command.Submit(std::nullopt, true);
  Check(activate.kind == CommandBarSubmissionKind::kProvider &&
            activate.value == "Aven docs" &&
            command.provider_name() == "Aven docs" && command.rows().empty(),
        "Provider activation must reset the query and expose the active "
        "provider");
  Check(provider_pending && !command.BeginHistory() &&
            !command.FinishHistory(*provider_pending, std::nullopt),
        "Provider activation must prevent and invalidate history requests");
  command.SetQuery("caf\xC3\xA9 & tabs");
  const auto provider_results = command.rows();
  const auto navigate = command.Submit();
  Check(
      provider_results.size() == 1 &&
          provider_results[0].kind == CommandBarRowKind::kNavigation &&
          navigate.kind == CommandBarSubmissionKind::kNavigate &&
          navigate.value == "https://example.org/docs?q=caf%C3%A9%20%26%20tabs",
      "Provider navigation must escape the query into its own URL template");
  command.ClearProvider();
  Check(command.provider_name().empty() && command.rows().size() == 1 &&
            command.Submit().value.starts_with("https://duckduckgo.com/"),
        "Clearing provider must return to the profile default search");
}

void CheckNavigationProfiles(const std::filesystem::path& root) {
  constexpr std::string_view personal = "B0000000-0000-0000-0000-000000000001";
  constexpr std::string_view work = "B0000000-0000-0000-0000-000000000002";
  constexpr std::string_view personal_space =
      "B0000000-0000-0000-0000-000000000003";
  constexpr std::string_view work_tab = "B0000000-0000-0000-0000-000000000004";
  constexpr std::string_view neutral = "https://example.org/";
  constexpr std::string_view assigned = "https://work.example.org/";
  const auto path = root / "profiles.json";
  std::ofstream(path) << R"json({
    "version": 1,
    "profiles": [
      {"id": "B0000000-0000-0000-0000-000000000001", "name": "Personal"},
      {"id": "B0000000-0000-0000-0000-000000000002", "name": "Work"}
    ],
    "spaces": [{
      "id": "B0000000-0000-0000-0000-000000000003", "name": "Personal",
      "symbol": "house.fill", "profileID": "B0000000-0000-0000-0000-000000000001",
      "tabs": [{
        "id": "B0000000-0000-0000-0000-000000000004", "url": "https://work.example.org/",
        "title": "Work", "pinned": false, "profileID": "B0000000-0000-0000-0000-000000000002"
      }]
    }],
    "selectedSpaceID": "B0000000-0000-0000-0000-000000000003",
    "websiteProfiles": {"work.example.org": "B0000000-0000-0000-0000-000000000002"}
  })json";
  std::string error;
  auto workspace = Workspace::Open(path, error);
  Check(workspace.has_value(), "Profile Workspace did not open");
  const auto created =
      Change(*workspace, WorkspaceAction::kAddProfile, {}, "  Research  ");
  const auto profile = Find(*workspace, WorkspaceRowKind::kProfile, created);
  Check(profile && profile->title == "Research" &&
            Find(*workspace, WorkspaceRowKind::kSpace, personal_space)
                ->selected(),
        "Creating a profile must trim its name and keep the current Space");
  const auto space =
      Change(*workspace, WorkspaceAction::kAddSpace, created, "Research Space");
  const auto row = Find(*workspace, WorkspaceRowKind::kSpace, space);
  Check(row && row->selected() && row->profile_id == created,
        "New Space must use the selected profile");
  Change(*workspace, WorkspaceAction::kSelectSpace, personal_space);
  const auto tab = Change(*workspace, WorkspaceAction::kAddTab, {}, neutral);
  const auto previous = Read(path);
  Check(workspace->CheckNavigationProfile(neutral, personal) ==
                NavigationProfileDecision::kAllowed &&
            workspace->CheckNavigationProfile(neutral, personal, tab) ==
                NavigationProfileDecision::kAllowed,
        "Ordinary navigation must stay in the effective profile");
  Check(workspace->CheckNavigationProfile(assigned, personal, tab) ==
                NavigationProfileDecision::kProfileMismatch &&
            workspace->CheckNavigationProfile(assigned, personal) ==
                NavigationProfileDecision::kProfileMismatch &&
            workspace->CheckNavigationProfile(neutral, work, tab) ==
                NavigationProfileDecision::kProfileMismatch,
        "Redirects or stale request contexts must never cross profiles");
  Check(workspace->CheckNavigationProfile(assigned, work, work_tab) ==
                NavigationProfileDecision::kAllowed &&
            workspace->CheckNavigationProfile(neutral, work, work_tab) ==
                NavigationProfileDecision::kAllowed &&
            workspace->CheckNavigationProfile(neutral, personal, work_tab) ==
                NavigationProfileDecision::kProfileMismatch,
        "Explicit tab profile must override its owning Space");
  Check(workspace->CheckNavigationProfile(neutral, personal, "bad") ==
                NavigationProfileDecision::kInvalid &&
            workspace->CheckNavigationProfile("https://user@example.org/",
                                              personal) ==
                NavigationProfileDecision::kInvalid,
        "Invalid tab IDs and credential-bearing navigation must fail closed");
  Check(
      workspace->Apply(WorkspaceAction::kAddTab, {}, assigned).status ==
              WorkspaceStatus::kUnsupported &&
          workspace->Apply(WorkspaceAction::kUpdateTab, tab, assigned).status ==
              WorkspaceStatus::kUnsupported &&
          workspace->Apply(WorkspaceAction::kAddProfile, {}, " ").status ==
              WorkspaceStatus::kInvalid &&
          workspace->Apply(WorkspaceAction::kAddSpace, "bad", "Wrong").status ==
              WorkspaceStatus::kInvalid &&
          Read(path) == previous &&
          Find(*workspace, WorkspaceRowKind::kTab, tab)->url == neutral,
      "Denied navigation and invalid changes must preserve Workspace state");
  auto split = workspace->NewSplitCommandBar();
  split.SetQuery(assigned);
  const auto split_rows = split.rows();
  Check(!split_rows.empty() && !split_rows[0].enabled &&
            split.SubmitSplit(0).kind ==
                aven::desktop::SplitCommandSubmissionKind::kNone &&
            Read(path) == previous && workspace->split_groups().empty(),
        "A split URL requiring another profile must fail without appending a "
        "pane");
  split.SetQuery("");
  const auto choices = split.rows();
  Check(choices.size() == 1 && choices[0].id == work_tab &&
            choices[0].enabled &&
            split.SubmitSplit().kind ==
                aven::desktop::SplitCommandSubmissionKind::kCommitted,
        "An existing tab may join in its own verified profile");
  workspace.reset();
  workspace = Workspace::Open(path, error);
  Check(workspace && Find(*workspace, WorkspaceRowKind::kProfile, created) &&
            Find(*workspace, WorkspaceRowKind::kSpace, space)->profile_id ==
                created &&
            Find(*workspace, WorkspaceRowKind::kTab, work_tab)->profile_id ==
                work,
        "Profiles and effective tab bindings must survive reopen");
}

void CheckNavigationShortcuts(const std::filesystem::path& root) {
  using Key = NavigationShortcut;
  using Target = NavigationShortcutTarget;
  const auto path = root / "shortcuts.json";
  std::string error;
  auto workspace = Workspace::Open(path, error);
  Check(workspace.has_value(), "Shortcut Workspace did not open");
  const auto personal = Find(*workspace, WorkspaceRowKind::kSpace)->id;
  const auto resolves = [&](Key key, Target target, std::string_view id,
                            bool focus, int32_t ordinal = 0,
                            bool closing = false) {
    const auto result =
        workspace->ResolveNavigationShortcut(key, ordinal, closing);
    return result.target == target && result.id == id && result.focus == focus;
  };
  Check(resolves(Key::kNextTab, Target::kNone, {}, false) &&
            resolves(Key::kLastTab, Target::kNone, {}, false),
        "An empty Space must not resolve a tab shortcut");
  const auto regular = Change(*workspace, WorkspaceAction::kAddTab, {},
                              "https://example.org/regular");
  const auto pin = Change(*workspace, WorkspaceAction::kAddTab, {},
                          "https://example.org/pin");
  const auto essential = Change(*workspace, WorkspaceAction::kAddTab, {},
                                "https://example.org/essential");
  Change(*workspace, WorkspaceAction::kPinTab, pin);
  Change(*workspace, WorkspaceAction::kMakeEssential, essential);
  Change(*workspace, WorkspaceAction::kSelectTab, regular);
  const auto work = Change(*workspace, WorkspaceAction::kAddSpace, {}, "Work");
  Change(*workspace, WorkspaceAction::kSelectSpace, personal);
  const auto previous = Read(path);
  Check(resolves(Key::kNumberedTab, Target::kTab, essential, true, 1) &&
            resolves(Key::kNumberedTab, Target::kTab, pin, true, 2) &&
            resolves(Key::kLastTab, Target::kTab, regular, true) &&
            resolves(Key::kNextTab, Target::kTab, essential, true) &&
            resolves(Key::kPreviousTab, Target::kTab, pin, true),
        "Tab shortcuts must follow and wrap the displayed sidebar order");
  Check(
      resolves(Key::kNumberedSpace, Target::kSpace, work, false, 2) &&
          resolves(Key::kNextSpace, Target::kSpace, work, true) &&
          resolves(Key::kPreviousSpace, Target::kSpace, work, true),
      "Relative Space shortcuts must wrap and request focus; numbered keep it");
  Check(resolves(Key::kNumberedTab, Target::kNone, {}, false, 0) &&
            resolves(Key::kNumberedTab, Target::kNone, {}, false, 9) &&
            resolves(Key::kNumberedSpace, Target::kNone, {}, false, 10) &&
            resolves(Key::kNumberedSpace, Target::kNone, {}, false, 3) &&
            resolves(Key::kNextTab, Target::kNone, {}, false, 1) &&
            resolves(Key::kNextTab, Target::kNone, {}, false, 0, true) &&
            resolves(Key::kNextSpace, Target::kNone, {}, false, 0, true),
        "Invalid ordinals and an in-progress close must be unavailable");
  Check(Read(path) == previous &&
            Find(*workspace, WorkspaceRowKind::kTab, regular)->selected() &&
            Find(*workspace, WorkspaceRowKind::kSpace, personal)->selected(),
        "Resolving a shortcut must not commit selection or write Workspace");
  Change(*workspace, WorkspaceAction::kTogglePins);
  Check(resolves(Key::kNumberedTab, Target::kTab, regular, true, 2),
        "Shortcut order must skip collapsed pins");
}

void CheckFindAction() {
  using aven::desktop::ResolveFindAction;
  Check(aven_core_find_action("", 1, 1) == AVEN_FIND_STOP &&
            aven_core_find_action(nullptr, 1, 0) == AVEN_FIND_STOP &&
            ResolveFindAction("\xFF", false, false) == AVEN_FIND_STOP &&
            ResolveFindAction(std::string_view("a\0b", 3), true, true) ==
                AVEN_FIND_STOP,
        "Empty or invalid find input must stop the search");
  Check(
      ResolveFindAction(" ", true, false) == AVEN_FIND_SEARCH_INITIAL_FORWARD &&
          ResolveFindAction("caf\xC3\xA9", false, false) ==
              AVEN_FIND_SEARCH_INITIAL_BACKWARD &&
          ResolveFindAction("word", true, true) ==
              AVEN_FIND_SEARCH_NEXT_FORWARD &&
          ResolveFindAction("word", false, true) ==
              AVEN_FIND_SEARCH_NEXT_BACKWARD,
      "Find must preserve whitespace, Unicode, direction, and continuation");
}

void CheckPageActionPresentation() {
  const auto verify = [](const char* url, int32_t security, double zoom,
                         const char* expected, int32_t percent,
                         int32_t insecure) {
    int32_t actual_percent = -1;
    int32_t actual_insecure = -1;
    char* title = aven_core_page_action_presentation(
        url, security, zoom, &actual_percent, &actual_insecure);
    const bool title_matches =
        expected ? title && std::string_view(title) == expected
                 : title == nullptr;
    aven_core_dispose_string(title);
    Check(
        title_matches && actual_percent == percent &&
            actual_insecure == insecure,
        "Page Actions must project Swift wording and validated output values");
  };
  constexpr const char* https = "https://example.org/a%20page";
  verify("http://example.org/", AVEN_PAGE_SECURITY_UNKNOWN, 1.0,
         "Connection is not secure", 100, 1);
  verify(https, AVEN_PAGE_SECURITY_UNKNOWN, 1.125,
         "Connection information unavailable", 113, 0);
  verify(https, AVEN_PAGE_SECURITY_WARNING, 0.2, "Connection is not secure", 20,
         1);
  verify(https, AVEN_PAGE_SECURITY_SECURE, 6.0, "Connection is secure", 600, 0);
  verify(https, AVEN_PAGE_SECURITY_DANGEROUS, 1.0, "Connection is dangerous",
         100, 1);
  verify("http://example.org/", AVEN_PAGE_SECURITY_SECURE, 1.0, nullptr, 0, 0);
  for (const char* url :
       {static_cast<const char*>(nullptr), "", "\xFF", "https:///",
        "https://example.org/a b", "https://user:secret@example.org/",
        "file:///etc/hosts"}) {
    verify(url, AVEN_PAGE_SECURITY_UNKNOWN, 1.0, nullptr, 0, 0);
  }
  for (double factor :
       {-1.0, 0.0, 0.19, 6.01, std::numeric_limits<double>::max(),
        std::numeric_limits<double>::infinity(),
        std::numeric_limits<double>::quiet_NaN()}) {
    verify(https, AVEN_PAGE_SECURITY_UNKNOWN, factor, nullptr, 0, 0);
  }
  verify(https, -1, 1.0, nullptr, 0, 0);
  verify(https, 4, 1.0, nullptr, 0, 0);

  int32_t output = -1;
  Check(!aven_core_page_action_presentation(https, AVEN_PAGE_SECURITY_UNKNOWN,
                                            1.0, &output, nullptr) &&
            output == 0,
        "Page Actions must clear the zoom output when insecure is absent");
  output = -1;
  Check(!aven_core_page_action_presentation(https, AVEN_PAGE_SECURITY_UNKNOWN,
                                            1.0, nullptr, &output) &&
            output == 0,
        "Page Actions must clear the insecure output when zoom is absent");
  output = -1;
  Check(!aven_core_page_action_presentation(https, AVEN_PAGE_SECURITY_UNKNOWN,
                                            1.0, &output, &output) &&
            output == 0,
        "Page Actions must reject overlapping output slots");
}

void CheckDownloads(const std::filesystem::path& root) {
  using aven::desktop::Downloads;
  using aven::desktop::DownloadUpdate;
  constexpr std::string_view personal = "C0000000-0000-0000-0000-000000000001";
  constexpr std::string_view work = "C0000000-0000-0000-0000-000000000002";
  const auto destination =
      (root / std::filesystem::path(u8"caf\u00E9.txt")).u8string();
  const auto path = reinterpret_cast<const char*>(destination.c_str());
  Downloads downloads;
  Check(downloads.rows().empty() && !downloads.overall_progress(),
        "A new downloads session must be empty");
  Check(downloads.Update({.transfer_id = 42,
                          .profile_id = personal,
                          .name = "caf\xC3\xA9.txt",
                          .path = path,
                          .source = "https://example.org/a",
                          .mime = "text/plain",
                          .received = 10,
                          .total = 20}) &&
            downloads.Update({.transfer_id = 42,
                              .profile_id = work,
                              .name = "Work",
                              .path = path,
                              .received = 2,
                              .total = -1}) &&
            downloads.Update({.transfer_id = 43,
                              .profile_id = personal,
                              .name = "Second",
                              .path = path,
                              .received = 20,
                              .total = 100}),
        "Concurrent transfer IDs must be scoped to a profile");
  const auto personal_rows = downloads.rows(personal);
  const auto work_rows = downloads.rows(work);
  Check(personal_rows.size() == 2 && personal_rows[0].transfer_id == 43 &&
            personal_rows[1].name == "caf\xC3\xA9.txt" &&
            personal_rows[1].progress == 0.5 && work_rows.size() == 1 &&
            work_rows[0].name == "Work" && !work_rows[0].progress &&
            downloads.rows().size() == 3 && downloads.rows("invalid").empty(),
        "Newest first and profile filters must preserve each transfer");
  Check(downloads.overall_progress(personal) == 0.25 &&
            !downloads.overall_progress(work) && !downloads.overall_progress(),
        "Overall progress must be byte weighted and unknown when needed");
  Check(personal_rows[0].can_pause && personal_rows[0].can_cancel &&
            !personal_rows[0].can_resume_now &&
            downloads.Update({.transfer_id = 43,
                              .profile_id = personal,
                              .received = 20,
                              .total = 100,
                              .paused = true,
                              .can_resume = true}),
        "An active transfer must support pause and cancel");
  const auto paused = downloads.rows(personal)[0];
  Check(paused.can_resume_now && !paused.can_pause && paused.can_cancel &&
            paused.status == "Paused",
        "A paused transfer must expose resume in place of pause");
  Check(downloads.Update({.transfer_id = 42,
                          .profile_id = personal,
                          .state = AVEN_DOWNLOAD_COMPLETE,
                          .received = 21,
                          .total = 20,
                          .speed = 5,
                          .paused = true}) &&
            !downloads.Update({.transfer_id = 42,
                               .profile_id = personal,
                               .received = 1,
                               .total = 20}),
        "Terminal snapshots must not reopen on a stale event");
  const auto done = downloads.rows(personal)[1];
  Check(done.progress == 1 && done.speed == 0 && !done.paused &&
            !done.can_cancel && done.status == "Completed" &&
            downloads.overall_progress(personal) == 0.2,
        "Completion must clamp progress and leave the active total");
  const std::unique_ptr<void, decltype(&aven_core_downloads_close)> raw(
      aven_core_downloads_open(), aven_core_downloads_close);
  Check(
      !downloads.Update(
          {.transfer_id = 43, .profile_id = personal, .path = "relative"}) &&
          !downloads.Update({.transfer_id = 44,
                             .profile_id = personal,
                             .path = "relative"}) &&
          !downloads.Update({.transfer_id = 44,
                             .profile_id = personal,
                             .path = path,
                             .source = "https://user@example.org/"}) &&
          !aven_core_downloads_update(raw.get(), 44, personal.data(), nullptr,
                                      path, nullptr, nullptr, 100, 0, 0, 0, 0),
      "Unsafe or altered metadata and invalid states must fail closed");
  DownloadUpdate failed{.transfer_id = 44,
                        .profile_id = work,
                        .state = AVEN_DOWNLOAD_INTERRUPTED,
                        .blocked = true};
  Check(downloads.Update(failed) && downloads.rows(work)[0].blocked &&
            !downloads.rows(work)[0].can_resume_now &&
            downloads.rows(work)[0].status == "Blocked" &&
            Downloads().rows().empty(),
        "A blocked failure can be projected with no path and no persistence");
#if defined(_WIN32)
  Downloads network;
  constexpr std::string_view unc = R"(\\Mac\Home\Downloads\aven-private.txt)";
  Check(network.Update({.transfer_id = 100,
                        .profile_id = personal,
                        .name = "aven-private.txt",
                        .path = unc,
                        .received = 10,
                        .total = 30}) &&
            network.Update({.transfer_id = 100,
                            .profile_id = personal,
                            .state = AVEN_DOWNLOAD_COMPLETE,
                            .received = 30,
                            .total = 30}) &&
            network.rows(personal).size() == 1 &&
            network.rows(personal)[0].status == "Completed" &&
            network.rows(personal)[0].progress == 1 &&
            !network.rows(personal)[0].can_pause &&
            !network.rows(personal)[0].can_cancel && network.rows(work).empty(),
        "Normal UNC metadata must retain a completed profile-scoped row");
  Check(network.Update({.transfer_id = 101,
                        .profile_id = personal,
                        .path = R"(\\192.0.2.1\AvenShare\caf)"
                                "\xC3\xA9.txt",
                        .state = AVEN_DOWNLOAD_COMPLETE}) &&
            network.Update({.transfer_id = 102,
                            .profile_id = personal,
                            .path = path,
                            .state = AVEN_DOWNLOAD_COMPLETE,
                            .blocked = true}) &&
            network.rows(personal)[0].blocked &&
            network.rows(personal)[0].status == "Blocked" &&
            !network.rows(personal)[0].can_resume_now,
        "UNC metadata must preserve Unicode and existing blocked-local policy");
  constexpr std::string_view joined_name =
      "\xF0\x9F\x91\xA9\xE2\x80\x8D\xF0\x9F\x92\xBB.txt";
  const auto joined_drive =
      std::string(R"(C:\Aven\)") + std::string(joined_name);
  const auto joined_unc =
      std::string(R"(\\server\share\)") + std::string(joined_name);
  Check(network.Update({.transfer_id = 103,
                        .profile_id = personal,
                        .name = joined_name,
                        .path = joined_drive,
                        .state = AVEN_DOWNLOAD_COMPLETE}) &&
            network.Update({.transfer_id = 104,
                            .profile_id = personal,
                            .name = joined_name,
                            .path = joined_unc,
                            .state = AVEN_DOWNLOAD_COMPLETE}) &&
            network.rows(personal)[0].name == joined_name &&
            network.Update({.transfer_id = 105,
                            .profile_id = personal,
                            .path = R"(\\server\share\)"
                                    "\xE2\x80\x8F.txt",
                            .state = AVEN_DOWNLOAD_COMPLETE}),
        "Drive and UNC metadata must preserve emoji ZWJ and format characters");
  Check(network.Update({.transfer_id = 106,
                        .profile_id = personal,
                        .path = "C:\\Aven\\legacy\n\xC2\x85\x7F.txt",
                        .state = AVEN_DOWNLOAD_COMPLETE}),
        "UNC syntax changes must preserve previously accepted drive metadata");
  for (const std::string_view invalid : {"",
                                         "relative",
                                         R"(\relative)",
                                         R"(C:relative)",
                                         R"(\\server)",
                                         R"(\\server\share)",
                                         R"(\\server\\file)",
                                         R"(\\\server\share\file)",
                                         R"(\\server\share\\file)",
                                         R"(\\server\share\file\)",
                                         R"(\\server\share\.\file)",
                                         R"(\\server\share\..\file)",
                                         R"(\\?\UNC\server\share\file)",
                                         R"(\\.\C:\file)",
                                         R"(\??\C:\file)",
                                         "//server/share/file",
                                         R"(\\server/share/file)",
                                         R"(\\server\share\file:stream)",
                                         R"(\\server\share\file.)",
                                         R"(\\server\share\file )",
                                         R"(\\server\share\NUL.txt)",
                                         R"(\\server\share\COM1\file)",
                                         R"(\\server\share\LPT)"
                                         "\xC2\xB2.txt",
                                         R"(\\server\share\bad)"
                                         "\n.txt",
                                         R"(\\server\share\bad)"
                                         "\xC2\x85.txt",
                                         R"(\\server\share\bad)"
                                         "\x7F.txt"}) {
    Check(!network.Update({.transfer_id = 200,
                           .profile_id = personal,
                           .path = invalid,
                           .state = AVEN_DOWNLOAD_COMPLETE}),
          "Malformed, relative, namespace and control paths must be refused");
  }
  const auto nul_path = std::string(unc) + std::string("\0hidden", 7);
  Check(!network.Update({.transfer_id = 200,
                         .profile_id = personal,
                         .path = nul_path,
                         .state = AVEN_DOWNLOAD_COMPLETE}) &&
            network.rows(personal).size() == 7,
        "Embedded NUL must be refused without changing accepted metadata");
#endif
}

void CheckCommandHistory(const std::filesystem::path& root) {
  using aven::desktop::CommandHistoryMatch;
  std::string error;
  const auto path = root / "history.json";
  auto workspace = Workspace::Open(path, error);
  Check(workspace.has_value(), "History Workspace did not open");
  const auto personal = Find(*workspace, WorkspaceRowKind::kSpace);
  Check(personal.has_value(), "History Workspace missing Space");
  const auto other =
      Change(*workspace, WorkspaceAction::kAddSpace, {}, "Other");
  Change(*workspace, WorkspaceAction::kSelectSpace, personal->id);
  const auto archived = Change(*workspace, WorkspaceAction::kAddTab, {},
                               "https://example.org/closed", "Closed");
  Change(*workspace, WorkspaceAction::kCloseTab, archived);
  const auto live = Change(*workspace, WorkspaceAction::kAddTab, {},
                           "https://example.org/live", "Live");
  const auto selected = Change(*workspace, WorkspaceAction::kAddTab, {},
                               "https://example.org/selected", "Selected");
  auto command = workspace->NewCommandBar(false);
  const auto blank = command.BeginHistory();
  Check(blank && blank->query.empty() &&
            blank->profile_id == personal->profile_id,
        "Blank command history must be scoped to the active profile");
  command.SetQuery("  example.org/query  ");
  const auto previous = command.BeginHistory();
  command.SetQuery("another query");
  command.SetQuery("  example.org/query  ");
  const auto current = command.BeginHistory();
  Check(previous && current && current->query == "example.org/query" &&
            previous->token != current->token &&
            !command.FinishHistory(*blank, std::nullopt) &&
            !command.FinishHistory(*previous, std::nullopt),
        "A new request must invalidate stale queries and generations");
  auto wrong_profile = *current;
  wrong_profile.profile_id = "D0000000-0000-0000-0000-000000000001";
  const CommandHistoryMatch rows[] = {
      {"https://example.org/query?utm_source=skip", "Duplicate of direct", 1},
      {"https://example.org/ranked?secret=1#fragment", std::string(2200, 'a'),
       10},
      {"https://example.org/ranked?secret=1&utm_medium=skip#fragment",
       "Duplicate", 11},
      {"https://user@example.org/credential", "Rejected", 20},
      {"file:///etc/hosts", "Unsupported", 20},
      {"https://example.org/bad-date", "Rejected", -1},
      {"https://example.org/another", "Ranked second", 30},
  };
  Check(!command.FinishHistory(wrong_profile, rows) &&
            !command.FinishHistory(*current,
                                   std::vector<CommandHistoryMatch>(21)) &&
            command.FinishHistory(*current, rows) &&
            !command.FinishHistory(*current, std::nullopt),
        "History may finish once for the matching profile and generation");
  auto visible = command.rows();
  Check(visible.size() == 3 &&
            visible[0].kind == CommandBarRowKind::kNavigation &&
            visible[1].kind == CommandBarRowKind::kHistory &&
            visible[1].title.size() == 2048 &&
            visible[1].detail == "https://example.org/ranked" &&
            visible[2].title == "Ranked second" &&
            command.Submit(1).value ==
                "https://example.org/ranked?secret=1#fragment",
        "History must preserve engine rank and navigate the original URL");

  command.SetQuery("");
  const auto mixed = command.BeginHistory();
  const CommandHistoryMatch duplicates[] = {
      {"https://example.org/live?utm_source=skip", "Duplicate of live", 10},
      {"https://example.org/closed?utm_source=skip", "Visited", 11},
      {"https://example.org/3", "Three", 12},
      {"https://example.org/4", "Four", 13},
      {"https://example.org/5", "Five", 14},
      {"https://example.org/6", "Six", 15},
      {"https://example.org/7", "Beyond limit", 16},
  };
  Check(mixed && command.FinishHistory(*mixed, duplicates),
        "Blank command history must accept matching engine results");
  visible = command.rows();
  Check(visible.size() == 6 && visible[0].kind == CommandBarRowKind::kOpenTab &&
            visible[0].id == live &&
            visible[1].kind == CommandBarRowKind::kHistory &&
            visible[1].title == "Visited" && visible[5].title == "Six",
        "Open tabs precede history; history deduplicates against closed tabs "
        "and caps at five");
  auto pending = command.BeginHistory();
  Change(*workspace, WorkspaceAction::kSelectSpace, other);
  Change(*workspace, WorkspaceAction::kSelectSpace, personal->id);
  Check(pending && !command.FinishHistory(*pending, rows),
        "Switching Spaces away and back invalidates the pending history "
        "generation");
  pending = command.BeginHistory();
  Change(*workspace, WorkspaceAction::kSelectTab, live);
  Change(*workspace, WorkspaceAction::kSelectTab, selected);
  Check(pending && !command.FinishHistory(*pending, rows),
        "Switching tabs away and back invalidates the pending history "
        "generation");
  pending = command.BeginHistory();
  Check(pending && command.FinishHistory(*pending, std::nullopt) &&
            command.history_unavailable(),
        "Engine failure must surface the history unavailable state");
  command.SetQuery(std::string(2049, 'a'));
  Check(!command.BeginHistory() && !command.history_unavailable(),
        "Oversized history queries must not escape the command session");
}

void CheckSplitGroups(const std::filesystem::path& root) {
  using aven::desktop::SplitLayout;
  std::string error;
  const auto path = root / "splits.json";
  auto workspace = Workspace::Open(path, error);
  Check(workspace.has_value(), "Split Workspace did not open");
  const auto personal = Find(*workspace, WorkspaceRowKind::kSpace)->id;
  const auto tab = [&](std::string_view url) {
    return Change(*workspace, WorkspaceAction::kAddTab, {}, url);
  };
  const auto a = tab("https://example.org/anchor");
  const auto b = tab("https://example.org/second");
  const auto c = tab("https://example.org/third");
  const auto d = tab("https://example.org/fourth");
  const auto e = tab("https://example.org/fifth");
  const auto f = tab("https://example.org/sixth");
  Change(*workspace, WorkspaceAction::kMakeEssential, a);
  Change(*workspace, WorkspaceAction::kAddTabToSplit, b, a, "stacked");
  auto groups = workspace->split_groups();
  Check(groups.size() == 1 && groups[0].anchor_id == a &&
            groups[0].layout == SplitLayout::kStacked &&
            groups[0].pane_ids == std::vector<std::string>{a, b} &&
            groups[0].selected_tab_id == b &&
            Find(*workspace, WorkspaceRowKind::kRegular, a) &&
            !Find(*workspace, WorkspaceRowKind::kEssential, a),
        "Split must retain the anchor row and focus the appended pane");
  const auto group_id = groups[0].id;
  Change(*workspace, WorkspaceAction::kAddTabToSplit, c, {}, "topRow");
  workspace.reset();
  workspace = Workspace::Open(path, error);
  Check(workspace.has_value(), "Three-pane workspace did not reopen");
  groups = workspace->split_groups();
  Check(groups.size() == 1 && groups[0].id == group_id &&
            groups[0].layout == SplitLayout::kTopRow &&
            groups[0].pane_ids == std::vector<std::string>{a, b, c} &&
            groups[0].selected_tab_id == c,
        "Saved three-pane group must retain its identity, order and focus");
  Change(*workspace, WorkspaceAction::kSetSplitLayout, group_id,
         "trailingColumn");
  groups = workspace->split_groups();
  Check(groups[0].id == group_id && groups[0].selected_tab_id == c &&
            groups[0].layout == SplitLayout::kTrailingColumn,
        "Changing a compatible layout must preserve focus and identity");
  Change(*workspace, WorkspaceAction::kAddTabToSplit, d, a);
  Change(*workspace, WorkspaceAction::kAddTabToSplit, f, e);
  workspace.reset();
  workspace = Workspace::Open(path, error);
  Check(workspace.has_value(), "Four-pane workspace did not reopen");
  groups = workspace->split_groups();
  const auto group =
      std::find_if(groups.begin(), groups.end(),
                   [&](const auto& group) { return group.id == group_id; });
  Check(groups.size() == 2 && group != groups.end() &&
            group->layout == SplitLayout::kGrid && group->anchor_id == a &&
            group->pane_ids == std::vector<std::string>{a, b, c, d} &&
            group->selected_tab_id.empty(),
        "Inactive four-pane group must still project in its sidebar");
  const auto other =
      Change(*workspace, WorkspaceAction::kAddSpace, {}, "Other");
  const auto foreign = tab("https://example.org/foreign");
  Check(workspace->split_groups().empty(), "Only active Space groups project");
  Change(*workspace, WorkspaceAction::kSelectSpace, personal);
  const auto before = Read(path);
  Check(
      !workspace->Apply(WorkspaceAction::kAddTabToSplit, a, a) &&
          !workspace->Apply(WorkspaceAction::kAddTabToSplit, foreign, a) &&
          !workspace->Apply(WorkspaceAction::kDetachSplitPane, foreign) &&
          !workspace->Apply(WorkspaceAction::kSetSplitLayout, group_id,
                            "stacked") &&
          !workspace->Apply(WorkspaceAction::kAddTabToSplit, f, a) &&
          Read(path) == before,
      "Duplicate, cross-Space, grouped, or incompatible edits must not write");
  Change(*workspace, WorkspaceAction::kDissolveSplit,
         workspace->split_groups()[1].id);
  Check(Find(*workspace, WorkspaceRowKind::kTab, f)->selected(),
        "Dissolving a group must keep its selected page");
  Check(workspace->Apply(WorkspaceAction::kAddTabToSplit, e, a).status ==
            WorkspaceStatus::kUnsupported,
        "A group may have at most four panes");
  Change(*workspace, WorkspaceAction::kSelectTab, d);
  auto command = workspace->NewCommandBar(false);
  const auto pending = command.BeginHistory();
  Change(*workspace, WorkspaceAction::kDetachSplitPane, c);
  Check(
      pending && !command.FinishHistory(*pending, std::nullopt) &&
          Find(*workspace, WorkspaceRowKind::kTab, d)->selected() &&
          Find(*workspace, WorkspaceRowKind::kRegular, c),
      "Changing visible members must invalidate history without moving focus");
  Change(*workspace, WorkspaceAction::kDetachSplitPane, d);
  groups = workspace->split_groups();
  Check(
      groups.size() == 1 && groups[0].id == group_id &&
          groups[0].pane_ids == std::vector<std::string>{a, b} &&
          groups[0].selected_tab_id == a &&
          Find(*workspace, WorkspaceRowKind::kRegular, d),
      "Detaching the focused pane must retain it and select a remaining pane");
  Change(*workspace, WorkspaceAction::kDetachSplitPane, b);
  Check(
      workspace->split_groups().empty() &&
          Find(*workspace, WorkspaceRowKind::kEssential, a) &&
          Find(*workspace, WorkspaceRowKind::kRegular, b) &&
          Find(*workspace, WorkspaceRowKind::kSpace, other),
      "Detaching from two panes must restore standalone rows and pin identity");

  const auto legacy_path = root / "legacy-splits.json";
  std::ofstream(legacy_path) << R"json({
    "version": 1,
    "profiles": [{"id":"E0000000-0000-0000-0000-000000000001","name":"Personal"}],
    "spaces": [{
      "id":"E0000000-0000-0000-0000-000000000002","name":"Personal","symbol":"house.fill",
      "profileID":"E0000000-0000-0000-0000-000000000001",
      "tabs":[
        {"id":"E0000000-0000-0000-0000-000000000003","url":"https://example.org/one","title":"One","pinned":false},
        {"id":"E0000000-0000-0000-0000-000000000004","url":"https://example.org/two","title":"Two","pinned":false},
        {"id":"E0000000-0000-0000-0000-000000000005","url":"https://example.org/three","title":"Three","pinned":false},
        {"id":"E0000000-0000-0000-0000-000000000006","url":"file:///tmp/example.html","title":"File","pinned":false}
      ],
      "selectedTabID":"E0000000-0000-0000-0000-000000000004",
      "splitTabIDs":["E0000000-0000-0000-0000-000000000003","E0000000-0000-0000-0000-000000000004","E0000000-0000-0000-0000-000000000005"],
      "splitLayout":"leadingColumn"
    }],
    "selectedSpaceID":"E0000000-0000-0000-0000-000000000002"
  })json";
  const auto encoded = legacy_path.u8string();
  const std::unique_ptr<void, decltype(&aven_core_workspace_close)> legacy(
      aven_core_workspace_open(reinterpret_cast<const char*>(encoded.c_str()),
                               nullptr, nullptr),
      aven_core_workspace_close);
  Check(static_cast<bool>(legacy), "Legacy workspace did not reopen");
  struct LegacyVisit {
    AvenCoreWorkspaceHandle handle;
    int panes = 0;
  } seen{legacy.get()};
  aven_core_workspace_visit_splits(
      legacy.get(), &seen,
      [](void* context, const char*, const char*, int32_t layout,
         const char* selected, const char*, int32_t index) {
        auto& seen = *static_cast<LegacyVisit*>(context);
        Check(layout == AVEN_SPLIT_LEADING_COLUMN && index == seen.panes++ &&
                  std::string_view(selected) ==
                      "E0000000-0000-0000-0000-000000000004",
              "Legacy three-pane layout must retain order and focus");
        int32_t status = -1;
        aven_core_dispose_string(aven_core_workspace_apply(
            seen.handle, AVEN_WORKSPACE_SET_SIDEBAR_VISIBLE, nullptr, "false",
            nullptr, &status, nullptr));
        Check(status == AVEN_WORKSPACE_INVALID,
              "Split visitors must reject reentrant workspace mutation");
      });
  Check(seen.panes == 3, "Legacy split must contain all saved panes");
  int32_t status = -1;
  aven_core_dispose_string(
      aven_core_workspace_apply(legacy.get(), AVEN_WORKSPACE_ADD_TAB_TO_SPLIT,
                                "E0000000-0000-0000-0000-000000000006", nullptr,
                                nullptr, &status, nullptr));
  Check(status == AVEN_WORKSPACE_UNSUPPORTED,
        "A page unsupported by the host must not join a split");
}

void CheckSplitCommands(const std::filesystem::path& root) {
  using aven::desktop::SplitCommandSubmissionKind;
  const auto path = root / "split-commands.json";
  std::string error;
  auto workspace = Workspace::Open(path, error);
  Check(workspace.has_value() && !workspace->NewSplitCommandBar(),
        "A split command requires a selected page");
  const auto candidate = Change(*workspace, WorkspaceAction::kAddTab, {},
                                "https://example.org/candidate", "Candidate");
  const auto original = Change(*workspace, WorkspaceAction::kAddTab, {},
                               "https://example.org/original", "Original");
  const auto duplicate =
      Change(*workspace, WorkspaceAction::kOpenInSplit, original);
  const auto copied = Find(*workspace, WorkspaceRowKind::kTab, duplicate);
  auto groups = workspace->split_groups();
  Check(
      duplicate != original && copied && copied->title == "Original" &&
          copied->url == "https://example.org/original" && groups.size() == 1 &&
          groups[0].pane_ids == std::vector<std::string>{original, duplicate} &&
          groups[0].selected_tab_id == original,
      "Open in Split must copy selected page metadata and keep original focus");
  const auto group = groups[0].id;
  Change(*workspace, WorkspaceAction::kOpenInSplit, duplicate);
  Check(workspace->split_groups()[0].selected_tab_id == duplicate &&
            workspace->split_groups()[0].pane_ids.size() == 2,
        "Open in Split selects an existing visible pane without duplication");
  const auto before = Read(path);
  {
    auto canceled = workspace->NewSplitCommandBar();
    canceled.SetQuery("https://example.org/canceled");
    Check(!canceled.rows().empty(),
          "A split command must project a direct row");
  }
  Check(Read(path) == before,
        "Closing a split command must leave Workspace untouched");
  auto stale = workspace->NewSplitCommandBar();
  const auto old_request = stale.BeginHistory();
  Check(static_cast<bool>(stale) && stale.rows().size() == 1 &&
            stale.rows()[0].id == candidate,
        "Open results must exclude both visible panes");
  Change(*workspace, WorkspaceAction::kSelectTab, original);
  Change(*workspace, WorkspaceAction::kSelectTab, duplicate);
  Check(old_request && !stale.FinishHistory(*old_request, std::nullopt) &&
            stale.rows().empty() &&
            stale.SubmitSplit().kind == SplitCommandSubmissionKind::kNone,
        "A changed split anchor selection must invalidate rows and history "
        "even after returning");
  auto split = workspace->NewSplitCommandBar();
  const auto rows = split.rows();
  Check(rows.size() == 1 && rows[0].id == candidate &&
            rows[0].action == "Add to Split" &&
            split.Submit().kind == CommandBarSubmissionKind::kNone,
        "Ordinary submit must never mutate a split command session");
  const auto add = split.SubmitSplit();
  Check(
      add.kind == SplitCommandSubmissionKind::kCommitted &&
          add.value == candidate &&
          workspace->split_groups()[0].selected_tab_id == candidate,
      "An open-tab split result must preserve and focus the existing identity");
  split = workspace->NewSplitCommandBar();
  split.SetQuery("https://user@example.org/unsafe");
  Check(split.rows().size() == 1 && !split.rows()[0].enabled &&
            split.SubmitSplit().kind == SplitCommandSubmissionKind::kNone &&
            workspace->split_groups()[0].pane_ids.size() == 3,
        "Invalid addresses must leave the split intact");
  split.SetQuery("https://example.org/fourth");
  Check(!split.rows().empty(), "Split destination must project before commit");
  const auto committed = split.SubmitSplit();
  Check(committed.kind == SplitCommandSubmissionKind::kCommitted &&
            !committed.value.empty() && !workspace->NewSplitCommandBar(),
        "New URL must append and split atomically, respecting the four-pane "
        "limit");
  workspace.reset();
  workspace = Workspace::Open(path, error);
  Check(workspace.has_value(), "Split command Workspace did not reopen");
  groups = workspace->split_groups();
  Check(groups.size() == 1 && groups[0].id == group &&
            groups[0].pane_ids == std::vector<std::string>{original, duplicate,
                                                           candidate,
                                                           committed.value} &&
            groups[0].selected_tab_id == committed.value &&
            Find(*workspace, WorkspaceRowKind::kTab, committed.value)->url ==
                "https://example.org/fourth",
        "Committed split must retain group and pane identities after reopen");
}

void CheckLinkPresentation(const std::filesystem::path& root) {
  using Decision = aven::desktop::LinkPresentationDecision;
  using Flags = aven::desktop::LinkPresentationFlags;
  const auto path = root / "link-presentation.json";
  std::string error;
  auto workspace = Workspace::Open(path, error);
  Check(workspace.has_value(), "Link presentation Workspace did not open");
  const auto personal = Find(*workspace, WorkspaceRowKind::kSpace);
  Check(personal.has_value(), "Link presentation needs a source Space");
  const auto first = Change(*workspace, WorkspaceAction::kAddTab, {},
                            "https://example.org/source");
  const auto second = Change(*workspace, WorkspaceAction::kAddTab, {},
                             "https://example.org/second");
  const auto work =
      Change(*workspace, WorkspaceAction::kAddProfile, {}, "Work");
  const auto other =
      Change(*workspace, WorkspaceAction::kAddSpace, work, "Other");
  Change(*workspace, WorkspaceAction::kSelectSpace, personal->id);
  constexpr std::string_view target = "https://example.org/preview";
  const auto resolve = [&](std::string_view tab, uint32_t flags) {
    return workspace->ResolveLinkPresentation(target, tab, personal->profile_id,
                                              flags);
  };
  Check(
      resolve(second, Flags::kShiftOnly) == Decision::kQuickView &&
          resolve(second, Flags::kGlanceChord) == Decision::kGlance &&
          resolve(second, Flags::kNoModifiers | Flags::kOpensNewPage) ==
              Decision::kNone &&
          resolve(second, Flags::kShiftOnly | Flags::kFromContextMenu) ==
              Decision::kNone &&
          resolve(second, Flags::kShiftOnly | Flags::kGlanceChord) ==
              Decision::kNone &&
          resolve(second, Flags::kShiftOnly | (1u << 31)) == Decision::kNone &&
          resolve(first, Flags::kShiftOnly) == Decision::kNone,
      "Link routing must recognize only eligible gestures from visible pages");
  Change(*workspace, WorkspaceAction::kPinTab, second);
  Check(resolve(second, Flags::kNoModifiers) == Decision::kNone &&
            resolve(second, Flags::kNoModifiers | Flags::kOpensNewPage) ==
                Decision::kQuickView,
        "Only an unmodified new-page link from a pinned tab previews");
  Change(*workspace, WorkspaceAction::kAddTabToSplit, first, second);
  Check(resolve(second, Flags::kShiftOnly) == Decision::kQuickView,
        "A visible but unfocused split pane may open Quick View");
  Change(*workspace, WorkspaceAction::kSelectSpace, other);
  Check(resolve(second, Flags::kShiftOnly) == Decision::kNone,
        "A previously visible pinned pane must stop routing after a Space "
        "switch");
  Change(*workspace, WorkspaceAction::kSelectSpace, personal->id);

  const auto saved = Read(path);
  Check(workspace->ResolveLinkPresentation(target, first, work,
                                           Flags::kShiftOnly) ==
                Decision::kProfileMismatch &&
            workspace->ResolveLinkPresentation(
                "https://user@example.org/", first, personal->profile_id,
                Flags::kShiftOnly) == Decision::kNone &&
            workspace->ResolveLinkPresentation(
                "javascript:alert(1)", first, personal->profile_id,
                Flags::kShiftOnly) == Decision::kNone &&
            workspace->ResolveLinkPresentation(
                std::string_view("https://example.org/\0x", 22), first,
                personal->profile_id, Flags::kShiftOnly) == Decision::kNone &&
            resolve("invalid", Flags::kShiftOnly) == Decision::kNone &&
            Read(path) == saved,
        "Wrong context and untrusted input must be denied without any write");
  workspace.reset();
  Check(!saved.empty() && saved.back() == '}',
        "Workspace fixture must contain a saved object");
  const auto website =
      "\n,\"websiteProfiles\":{\"other.example.org\":\"" + work + "\"}";
  std::ofstream(path) << saved.substr(0, saved.size() - 1) << website << '}';
  workspace = Workspace::Open(path, error);
  Check(workspace.has_value(),
        "Link presentation profile fixture did not reopen");
  const auto bound = Read(path);
  Check(workspace->ResolveLinkPresentation(
            "https://other.example.org/preview", first, personal->profile_id,
            Flags::kShiftOnly) == Decision::kProfileMismatch &&
            Read(path) == bound,
        "An assigned destination requiring another profile must be denied "
        "before I/O");
  workspace.reset();
  std::ofstream(path)
      << saved.substr(0, saved.size() - 1)
      << R"(,"preferences":{"peekShiftClick":false,"peekPinnedLinks":false,"glanceModifierClick":false}})";
  workspace = Workspace::Open(path, error);
  Check(workspace.has_value() &&
            resolve(first, Flags::kShiftOnly) == Decision::kNone &&
            resolve(second, Flags::kNoModifiers | Flags::kOpensNewPage) ==
                Decision::kNone &&
            resolve(first, Flags::kGlanceChord) == Decision::kNone,
        "Saved link presentation preferences must turn each trigger off");
}

void CheckQuickViewLifecycle(const std::filesystem::path& root) {
  using aven::desktop::kShiftOnly;
  const auto path = root / "quick-view.json";
  std::string error;
  auto workspace = Workspace::Open(path, error);
  Check(workspace.has_value(), "Quick View Workspace did not open");
  const auto space = Find(*workspace, WorkspaceRowKind::kSpace);
  const auto source = Change(*workspace, WorkspaceAction::kAddTab, {},
                             "https://example.org/source");
  const auto other =
      Change(*workspace, WorkspaceAction::kAddSpace, {}, "Other");
  Change(*workspace, WorkspaceAction::kSelectSpace, space->id);
  const auto saved = Read(path);
  constexpr std::string_view first_page =
      "F0000000-0000-0000-0000-000000000001";
  constexpr std::string_view second_page =
      "F0000000-0000-0000-0000-000000000002";
  constexpr std::string_view third_page =
      "F0000000-0000-0000-0000-000000000003";
  const auto begin = [&](std::string_view page) {
    return workspace->BeginQuickView("https://example.org/preview", source,
                                     space->profile_id, kShiftOnly, page);
  };
  const auto preview = begin(first_page);
  Check(!preview.empty() && begin(second_page).empty() && begin({}).empty(),
        "A Workspace must reserve at most one preview for a valid page "
        "generation");
  const auto token = workspace->RequestQuickViewClose(preview, first_page);
  Check(
      !token.empty() &&
          workspace->RequestQuickViewClose(preview, first_page).empty() &&
          !workspace->FinishQuickViewClose(preview, second_page, token, true) &&
          !workspace->DiscardQuickView(preview, first_page),
      "Pending close must reject duplicates, wrong pages, and discard");
  Check(
      workspace->FinishQuickViewClose(preview, first_page, token, false) &&
          !workspace->FinishQuickViewClose(preview, first_page, token, true) &&
          begin(second_page).empty(),
      "A matching veto must preserve the preview and invalidate its token");
  const auto retry = workspace->RequestQuickViewClose(preview, first_page);
  Check(
      !retry.empty() && retry != token &&
          workspace->FinishQuickViewClose(preview, first_page, retry, true) &&
          !workspace->FinishQuickViewClose(preview, first_page, retry, true) &&
          begin(first_page).empty(),
      "Commit must retire the preview exactly once and reject reused page "
      "generations");
  const auto failed_creation = begin(second_page);
  Check(!failed_creation.empty() &&
            !workspace->DiscardQuickView(preview, second_page) &&
            !workspace->DiscardQuickView(failed_creation, first_page) &&
            workspace->DiscardQuickView(failed_creation, second_page) &&
            begin(second_page).empty(),
        "Discard must release only the exact failed native creation");
  const auto stale = begin(third_page);
  Check(
      !stale.empty() && Read(path) == saved &&
          Find(*workspace, WorkspaceRowKind::kTab, source)->selected(),
      "Ephemeral previews must leave saved workspace and selection untouched");
  Change(*workspace, WorkspaceAction::kSelectSpace, other);
  const auto moved = Read(path);
  Check(begin("F0000000-0000-0000-0000-000000000004").empty(),
        "Registration must revalidate source visibility after a Space change");
  const auto cleanup = workspace->RequestQuickViewClose(stale, third_page);
  Check(!cleanup.empty() &&
            workspace->FinishQuickViewClose(stale, third_page, cleanup, true) &&
            Read(path) == moved,
        "The exact old preview can be cleaned up after the source becomes "
        "hidden");
}

void CheckQuickViewPromotion(const std::filesystem::path& root) {
  using aven::desktop::kShiftOnly;
  constexpr char source[] = "C0000000-0000-0000-0000-000000000005";
  constexpr char personal[] = "C0000000-0000-0000-0000-000000000001";
  constexpr char work[] = "C0000000-0000-0000-0000-000000000002";
  constexpr char home_space[] = "C0000000-0000-0000-0000-000000000003";
  constexpr char work_space[] = "C0000000-0000-0000-0000-000000000004";
  constexpr char first_page[] = "C0000000-0000-0000-0000-000000000010";
  constexpr char second_page[] = "C0000000-0000-0000-0000-000000000011";
  constexpr char link[] = "https://work.example/preview";
  constexpr char committed[] = "https://neutral.example/after-redirect?a=1";
  const auto path = root / "quick-view-promotion.json";
  std::ofstream(path) << R"json({
    "version": 1,
    "profiles": [
      {"id": "C0000000-0000-0000-0000-000000000001", "name": "Personal"},
      {"id": "C0000000-0000-0000-0000-000000000002", "name": "Work"}
    ],
    "spaces": [
      {"id": "C0000000-0000-0000-0000-000000000003", "name": "Home", "symbol": "house.fill",
       "profileID": "C0000000-0000-0000-0000-000000000001", "selectedTabID": "C0000000-0000-0000-0000-000000000006",
       "tabs": [{"id": "C0000000-0000-0000-0000-000000000005", "url": "https://work.example/source",
                 "title": "Source", "pinned": false, "profileID": "C0000000-0000-0000-0000-000000000002"},
                {"id": "C0000000-0000-0000-0000-000000000006", "url": "https://other.example/",
                 "title": "Focused pane", "pinned": false}],
       "splits": [{"id": "C0000000-0000-0000-0000-000000000007", "layout": "sideBySide",
                   "tabIDs": ["C0000000-0000-0000-0000-000000000005", "C0000000-0000-0000-0000-000000000006"],
                   "anchor": "C0000000-0000-0000-0000-000000000005"}]},
      {"id": "C0000000-0000-0000-0000-000000000004", "name": "Work", "symbol": "briefcase",
       "profileID": "C0000000-0000-0000-0000-000000000002", "tabs": []}
    ],
    "selectedSpaceID": "C0000000-0000-0000-0000-000000000003",
    "websiteProfiles": {"work.example": "C0000000-0000-0000-0000-000000000002",
                        "personal.example": "C0000000-0000-0000-0000-000000000001"}
  })json";
  std::string error;
  auto workspace = Workspace::Open(path, error);
  Check(workspace.has_value(), "Promotion Workspace did not open");
  const auto preview =
      workspace->BeginQuickView(link, source, work, kShiftOnly, first_page);
  Check(!preview.empty() &&
            !Find(*workspace, WorkspaceRowKind::kTab, source)->selected(),
        "A visible unfocused split pane must be eligible");
  const auto saved = Read(path);
  const auto promote = [&](std::string_view profile, std::string_view url,
                           std::string_view page = {}) {
    return workspace->PromoteQuickView(
        preview, page.empty() ? first_page : page, profile, url, "Caf\xC3\xA9");
  };
  Check(
      promote(work, committed, second_page).status ==
              WorkspaceStatus::kInvalid &&
          workspace->PromoteQuickView("stale", first_page, work, committed, {})
                  .status == WorkspaceStatus::kInvalid &&
          promote(personal, committed).status ==
              WorkspaceStatus::kUnsupported &&
          promote(work, "https://personal.example/").status ==
              WorkspaceStatus::kUnsupported &&
          promote(work, "https://user:secret@neutral.example/").status ==
              WorkspaceStatus::kUnsupported &&
          promote(work, "about:blank").status ==
              WorkspaceStatus::kUnsupported &&
          Read(path) == saved,
      "Stale, cross-profile, and unsafe promotion must preserve the preview");
  const auto token = workspace->RequestQuickViewClose(preview, first_page);
  Check(
      !token.empty() &&
          promote(work, committed).status == WorkspaceStatus::kInvalid &&
          workspace->FinishQuickViewClose(preview, first_page, token, false) &&
          Read(path) == saved,
      "A pending unload forbids adoption and a veto preserves the preview");
  Change(*workspace, WorkspaceAction::kSelectSpace, work_space);
  const auto changed = Read(path);
  Check(promote(work, committed).status == WorkspaceStatus::kInvalid &&
            Read(path) == changed,
        "Promotion cannot adopt a preview after its source disappears");
  Change(*workspace, WorkspaceAction::kSelectSpace, home_space);

  const auto before_failure = Read(path);
  const auto backup = root / "quick-view-before-save.json";
  std::filesystem::rename(path, backup);
  std::filesystem::create_directory(path);
  const auto failed = promote(work, committed);
  Check(!failed && !failed.error.empty() && Read(backup) == before_failure &&
            !Find(*workspace, WorkspaceRowKind::kTab, preview) &&
            Find(*workspace, WorkspaceRowKind::kSpace, home_space)->selected(),
        "A rejected save leaves preview, original pane and Space intact");
  std::filesystem::remove(path);
  std::filesystem::rename(backup, path);
  const auto promoted = promote(work, committed);
  const auto tab = Find(*workspace, WorkspaceRowKind::kTab, preview);
  Check(promoted && promoted.id == preview && tab && tab->selected() &&
            tab->container_id == work_space && tab->profile_id == work &&
            tab->url == committed && tab->title == "Caf\xC3\xA9" &&
            workspace->archive_rows().empty() &&
            workspace->RequestQuickViewClose(preview, first_page).empty() &&
            !workspace->DiscardQuickView(preview, first_page) &&
            promote(work, committed).status == WorkspaceStatus::kInvalid,
        "Successful retry adopts the exact identity into the compatible Space");

  Change(*workspace, WorkspaceAction::kSelectSpace, home_space);
  const auto fresh =
      workspace->BeginQuickView(link, source, work, kShiftOnly, second_page);
  Check(!fresh.empty(), "Adoption must retire the previous auxiliary session");
  const auto current =
      workspace->PromoteQuickView(fresh, second_page, work, link, {});
  const auto current_tab = Find(*workspace, WorkspaceRowKind::kTab, fresh);
  Check(current && current.id == fresh && current_tab &&
            current_tab->selected() &&
            current_tab->container_id == home_space &&
            current_tab->profile_id == work && current_tab->title.empty() &&
            workspace->archive_rows().empty(),
        "Matching Website Profile permits adoption in the active Space with "
        "empty title");
  workspace.reset();
  workspace = Workspace::Open(path, error);
  Check(workspace &&
            Find(*workspace, WorkspaceRowKind::kTab, fresh)->selected() &&
            Find(*workspace, WorkspaceRowKind::kTab, preview)->selected() &&
            Find(*workspace, WorkspaceRowKind::kTab, source) &&
            workspace->split_groups().size() == 1 &&
            workspace->archive_rows().empty(),
        "Both adoptions and the original split persist across relaunch");

  // The same-profile destination may be absent when the source is explicitly
  // bound to a profile no Space uses.
  auto orphan_source = saved;
  const auto last_profile =
      orphan_source.rfind(work, orphan_source.find("selectedSpaceID"));
  Check(last_profile != orphan_source.npos, "Expected a Work Space profile");
  orphan_source.replace(last_profile, sizeof(work) - 1, personal);
  const auto orphan_path = root / "quick-view-orphan-profile.json";
  std::ofstream(orphan_path) << orphan_source;
  workspace = Workspace::Open(orphan_path, error);
  Check(workspace.has_value(), "Promotion with no matching Space did not open");
  const auto orphan =
      workspace->BeginQuickView(link, source, work, kShiftOnly, first_page);
  Check(!orphan.empty() &&
            workspace->PromoteQuickView(orphan, first_page, work, committed, {})
                    .status == WorkspaceStatus::kUnsupported &&
            Read(orphan_path) == orphan_source &&
            workspace->DiscardQuickView(orphan, first_page),
        "An absent compatible destination keeps the preview registered");
}

void CheckWindowQuickView(const std::filesystem::path& root) {
  using Owner = std::unique_ptr<void, decltype(&aven_core_workspace_close)>;
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  using String = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  const auto path = root / "window-quick-view.json";
  std::string error;
  auto seed = Workspace::Open(path, error);
  Check(seed.has_value(), "Scoped Quick View seed did not open");
  const auto home = Find(*seed, WorkspaceRowKind::kSpace).value();
  const auto source = Change(*seed, WorkspaceAction::kAddTab, {},
                             "https://example.org/home", "Home");
  const auto work_profile =
      Change(*seed, WorkspaceAction::kAddProfile, {}, "Work");
  const auto work_space =
      Change(*seed, WorkspaceAction::kAddSpace, work_profile, "Work");
  const auto work_source = Change(*seed, WorkspaceAction::kAddTab, {},
                                  "https://example.org/work", "Work");
  Change(*seed, WorkspaceAction::kSelectSpace, home.id);
  seed.reset();
  const auto open = [](const std::filesystem::path& file) {
    const auto path = file.u8string();
    return Owner(
        aven_core_workspace_open(reinterpret_cast<const char*>(path.c_str()),
                                 nullptr, nullptr),
        aven_core_workspace_close);
  };
  auto owner = open(path);
  auto foreign = open(root / "window-quick-view-foreign.json");
  Child child(aven_core_regular_window_open(owner.get(), nullptr),
              aven_core_regular_window_close);
  Child sibling(aven_core_regular_window_open(owner.get(), nullptr),
                aven_core_regular_window_close);
  Child outsider(aven_core_regular_window_open(foreign.get(), nullptr),
                 aven_core_regular_window_close);
  Check(owner && foreign && child && sibling && outsider,
        "Scoped Quick View owners did not open");
  const auto select = [](AvenCoreRegularWindowHandle window, int32_t action,
                         const std::string& target) {
    Check(aven_core_regular_window_select(window, action, target.c_str(),
                                          nullptr) == AVEN_WORKSPACE_OK,
          "Scoped Quick View child selection failed");
  };
  const auto selected = [](AvenCoreRegularWindowHandle window) {
    char* space = nullptr;
    char* tab = nullptr;
    Check(aven_core_regular_window_selection(window, &space, &tab) ==
              AVEN_WORKSPACE_OK,
          "Scoped Quick View child selection unavailable");
    const String owned_space(space, aven_core_dispose_string);
    const String owned_tab(tab, aven_core_dispose_string);
    return std::pair(std::string(space ? space : ""),
                     std::string(tab ? tab : ""));
  };
  const auto primary_selected = [&] {
    std::pair<std::string, std::string> result;
    aven_core_workspace_visit(
        owner.get(), &result,
        [](void* context, int32_t kind, const char* id, const char*,
           const char*, const char*, const char*, const char*, uint32_t flags) {
          if (!(flags & AVEN_WORKSPACE_SELECTED))
            return;
          auto& result =
              *static_cast<std::pair<std::string, std::string>*>(context);
          if (kind == AVEN_WORKSPACE_SPACE)
            result.first = id;
          if (kind == AVEN_WORKSPACE_TAB)
            result.second = id;
        });
    return result;
  };
  select(child.get(), AVEN_WORKSPACE_SELECT_SPACE, work_space);
  select(child.get(), AVEN_WORKSPACE_SELECT_TAB, work_source);
  select(sibling.get(), AVEN_WORKSPACE_SELECT_TAB, source);
  const auto begin = [&](AvenCoreRegularWindowHandle window,
                         const std::string& tab, const std::string& profile,
                         const char* page) {
    return String(aven_core_workspace_begin_quick_view_in_window(
                      owner.get(), window, "https://example.org/preview",
                      tab.c_str(), profile.c_str(), AVEN_LINK_SHIFT_ONLY, page),
                  aven_core_dispose_string);
  };
  const auto request = [&](AvenCoreRegularWindowHandle window, const char* id,
                           const char* page) {
    return String(aven_core_workspace_request_quick_view_close_in_window(
                      owner.get(), window, id, page),
                  aven_core_dispose_string);
  };
  const auto finish = [&](AvenCoreRegularWindowHandle window, const char* id,
                          const char* page, const char* token, int32_t closed) {
    return aven_core_workspace_finish_quick_view_close_in_window(
        owner.get(), window, id, page, token, closed);
  };
  const auto discard = [&](AvenCoreRegularWindowHandle window, const char* id,
                           const char* page) {
    return aven_core_workspace_discard_quick_view_in_window(owner.get(), window,
                                                            id, page);
  };
  const auto promote = [&](AvenCoreRegularWindowHandle window, const char* id,
                           const char* page, int32_t expected) {
    int32_t status = -1;
    char* error = nullptr;
    String tab(aven_core_workspace_promote_quick_view_in_window(
                   owner.get(), window, id, page, work_profile.c_str(),
                   "https://example.org/promoted", "Retained preview", &status,
                   &error),
               aven_core_dispose_string);
    const String message(error, aven_core_dispose_string);
    Check(status == expected && bool(tab) == (expected == AVEN_WORKSPACE_OK) &&
              bool(message) == (expected != AVEN_WORKSPACE_OK),
          "Scoped Quick View promotion returned an unexpected outcome");
    return tab;
  };
  const auto close_source = [&](AvenCoreRegularWindowHandle window,
                                const std::string& tab, int32_t expected) {
    int32_t status = -1;
    String token(aven_core_regular_window_begin_tab_close(
                     window, tab.c_str(),
                     "E0000000-0000-0000-0000-000000000099", &status, nullptr),
                 aven_core_dispose_string);
    Check(status == expected && bool(token) == (expected == AVEN_WORKSPACE_OK),
          "Preview source close conflict changed");
    return token;
  };
  const auto veto_source = [&](AvenCoreRegularWindowHandle window,
                               const std::string& tab, const char* token) {
    Check(aven_core_regular_window_finish_tab_close(
              window, tab.c_str(), "E0000000-0000-0000-0000-000000000099",
              token, 0, nullptr) == AVEN_WORKSPACE_OK,
          "Source close veto did not resolve");
  };
  constexpr char page1[] = "E0000000-0000-0000-0000-000000000001";
  constexpr char page2[] = "E0000000-0000-0000-0000-000000000002";
  constexpr char page3[] = "E0000000-0000-0000-0000-000000000003";
  constexpr char page4[] = "E0000000-0000-0000-0000-000000000004";
  constexpr char page5[] = "E0000000-0000-0000-0000-000000000005";
  constexpr char page6[] = "E0000000-0000-0000-0000-000000000006";
  constexpr char page7[] = "E0000000-0000-0000-0000-000000000007";
  const auto initial = Read(path);
  Check(aven_core_workspace_resolve_link_presentation(
            owner.get(), "https://example.org/preview", work_source.c_str(),
            work_profile.c_str(),
            AVEN_LINK_SHIFT_ONLY) == AVEN_LINK_PRESENTATION_NONE &&
            aven_core_workspace_resolve_link_presentation_in_window(
                owner.get(), child.get(), "https://example.org/preview",
                work_source.c_str(), work_profile.c_str(),
                AVEN_LINK_SHIFT_ONLY) == AVEN_LINK_PRESENTATION_QUICK_VIEW &&
            aven_core_workspace_resolve_link_presentation_in_window(
                owner.get(), outsider.get(), "https://example.org/preview",
                source.c_str(), home.profile_id.c_str(),
                AVEN_LINK_SHIFT_ONLY) == AVEN_LINK_PRESENTATION_NONE &&
            !begin(outsider.get(), source, home.profile_id, page1) &&
            aven_core_workspace_resolve_link_presentation_in_window(
                owner.get(), child.get(), "https://example.org/preview",
                work_source.c_str(), home.profile_id.c_str(),
                AVEN_LINK_SHIFT_ONLY) ==
                AVEN_LINK_PRESENTATION_PROFILE_MISMATCH &&
            !begin(child.get(), work_source, home.profile_id, page2) &&
            Read(path) == initial,
        "Scoped resolution must use the exact child, never primary or foreign "
        "fallback");
  const auto primary = begin(nullptr, source, home.profile_id, page1);
  const auto preview = begin(child.get(), work_source, work_profile, page2);
  Check(primary && preview &&
            !begin(child.get(), work_source, work_profile, page3) &&
            !begin(sibling.get(), source, home.profile_id, page1) &&
            !request(nullptr, preview.get(), page2) &&
            !request(sibling.get(), preview.get(), page2) &&
            !request(outsider.get(), preview.get(), page2) &&
            Read(path) == initial,
        "Each owner has one independent preview and globally fresh page "
        "generations");
  close_source(child.get(), work_source, AVEN_WORKSPACE_BUSY);
  const auto token = request(child.get(), preview.get(), page2);
  Check(
      token && !request(child.get(), preview.get(), page2) &&
          !finish(child.get(), preview.get(), page3, token.get(), 1) &&
          !finish(child.get(), preview.get(), page2, page3, 1) &&
          !finish(sibling.get(), preview.get(), page2, token.get(), 1) &&
          !discard(child.get(), preview.get(), page2),
      "Wrong owner/page/token and pending-close discard must refuse unchanged");
  promote(child.get(), preview.get(), page2, AVEN_WORKSPACE_INVALID);
  Check(finish(child.get(), preview.get(), page2, token.get(), 0) &&
            !finish(child.get(), preview.get(), page2, token.get(), 1),
        "Veto must preserve the preview and invalidate its token");
  const auto retry = request(child.get(), preview.get(), page2);
  Check(
      retry && std::string_view(retry.get()) != token.get() &&
          finish(child.get(), preview.get(), page2, retry.get(), 1) &&
          !finish(child.get(), preview.get(), page2, retry.get(), 1) &&
          !begin(child.get(), work_source, work_profile, page2) &&
          discard(nullptr, primary.get(), page1),
      "Close retires only its owner once and page generations remain retired");

  select(child.get(), AVEN_WORKSPACE_SELECT_SPACE, home.id);
  select(child.get(), AVEN_WORKSPACE_SELECT_TAB, source);
  const auto shared_saved = Read(path);
  const auto shared_primary = begin(nullptr, source, home.profile_id, page3);
  const auto shared_child = begin(child.get(), source, home.profile_id, page4);
  Check(shared_primary && shared_child,
        "Two owners may preview the same source with distinct native pages");
  close_source(sibling.get(), source, AVEN_WORKSPACE_BUSY);
  Check(discard(nullptr, shared_primary.get(), page3),
        "Primary preview discard failed");
  close_source(sibling.get(), source, AVEN_WORKSPACE_BUSY);
  Check(discard(child.get(), shared_child.get(), page4),
        "Child preview discard failed");
  const auto pending = close_source(sibling.get(), source, AVEN_WORKSPACE_OK);
  Check(!begin(child.get(), source, home.profile_id, page5),
        "Pending source unload must prevent a new preview");
  veto_source(sibling.get(), source, pending.get());
  Check(Read(path) == shared_saved,
        "Ephemeral reservations and vetoes must not persist");

  select(child.get(), AVEN_WORKSPACE_SELECT_SPACE, work_space);
  select(child.get(), AVEN_WORKSPACE_SELECT_TAB, work_source);
  const auto hidden = begin(child.get(), work_source, work_profile, page5);
  Check(bool(hidden), "Hidden-source cleanup needs a live preview");
  select(child.get(), AVEN_WORKSPACE_SELECT_SPACE, home.id);
  promote(child.get(), hidden.get(), page5, AVEN_WORKSPACE_INVALID);
  const auto hidden_close = request(child.get(), hidden.get(), page5);
  Check(
      hidden_close &&
          finish(child.get(), hidden.get(), page5, hidden_close.get(), 1),
      "An exact preview must remain closable after its source becomes hidden");

  select(child.get(), AVEN_WORKSPACE_SELECT_SPACE, work_space);
  const auto adoption = begin(child.get(), work_source, work_profile, page6);
  Check(bool(adoption), "Child adoption preview did not reserve");
  const auto primary_selection = primary_selected();
  const auto sibling_selection = selected(sibling.get());
  const auto child_selection = selected(child.get());
  const auto saved = Read(path);
  const auto backup = root / "window-quick-view-before-save.json";
  std::filesystem::rename(path, backup);
  std::filesystem::create_directory(path);
  promote(child.get(), adoption.get(), page6, AVEN_WORKSPACE_INVALID);
  Check(Read(backup) == saved && primary_selected() == primary_selection &&
            selected(sibling.get()) == sibling_selection &&
            selected(child.get()) == child_selection &&
            !begin(child.get(), work_source, work_profile, page7),
        "Rejected child save must preserve every selection, bytes and preview");
  std::filesystem::remove(path);
  std::filesystem::rename(backup, path);
  const auto adopted =
      promote(child.get(), adoption.get(), page6, AVEN_WORKSPACE_OK);
  Check(adopted && std::string_view(adopted.get()) == adoption.get() &&
            selected(child.get()) ==
                std::pair(work_space, std::string(adopted.get())) &&
            primary_selected() == primary_selection &&
            selected(sibling.get()) == sibling_selection &&
            !request(child.get(), adoption.get(), page6),
        "Successful child retry must adopt its identity without borrowing "
        "other selections");

  constexpr char page8[] = "E0000000-0000-0000-0000-000000000008";
  const auto survivor = begin(nullptr, source, home.profile_id, page8);
  Check(bool(survivor),
        "Primary preview must survive another owner's retirement");
  Child retiring(aven_core_regular_window_open(owner.get(), child.get()),
                 aven_core_regular_window_close);
  select(retiring.get(), AVEN_WORKSPACE_SELECT_TAB, work_source);
  const auto abandoned =
      begin(retiring.get(), work_source, work_profile, page7);
  Check(bool(abandoned), "Retiring child preview did not reserve");
  close_source(child.get(), work_source, AVEN_WORKSPACE_BUSY);
  retiring.reset();
  Check(
      !request(nullptr, abandoned.get(), page7) &&
          !request(child.get(), abandoned.get(), page7) &&
          !begin(sibling.get(), source, home.profile_id, page7),
      "Owner retirement removes only its preview and retains page tombstones");
  const auto survivor_close = request(nullptr, survivor.get(), page8);
  Check(survivor_close &&
            finish(nullptr, survivor.get(), page8, survivor_close.get(), 1),
        "Child retirement must preserve the other owner's exact preview");
  const auto after_retirement =
      close_source(child.get(), work_source, AVEN_WORKSPACE_OK);
  veto_source(child.get(), work_source, after_retirement.get());
  foreign.reset();
  Check(!begin(outsider.get(), source, home.profile_id,
               "E0000000-0000-0000-0000-000000000009"),
        "A retained child whose Workspace died must not fall back to primary");
  child.reset();
  sibling.reset();
  owner.reset();
  const auto reopened = Workspace::Open(path, error);
  Check(
      reopened && Find(*reopened, WorkspaceRowKind::kTab, adopted.get()) &&
          Find(*reopened, WorkspaceRowKind::kSpace, home.id)->selected() &&
          Find(*reopened, WorkspaceRowKind::kTab, source)->selected(),
      "Child adoption must persist its tab while retaining primary selection");
}

void CheckRecentTabs(const std::filesystem::path& root) {
  const auto path = root / "recent-tabs.json";
  std::string error;
  auto workspace = Workspace::Open(path, error);
  Check(workspace.has_value() && !workspace->NewRecentTabs(),
        "An empty Workspace must not open the recent switcher");
  const auto personal = Find(*workspace, WorkspaceRowKind::kSpace);
  const auto old = Change(*workspace, WorkspaceAction::kAddTab, {},
                          "https://example.org/older", "Older");
  Change(*workspace, WorkspaceAction::kPinTab, old);
  const auto profile =
      Change(*workspace, WorkspaceAction::kAddProfile, {}, "Work");
  const auto work =
      Change(*workspace, WorkspaceAction::kAddSpace, profile, "Work");
  const auto remote =
      Change(*workspace, WorkspaceAction::kAddTab, {},
             "https://example.org/remote", "Caf\xC3\xA9 work page");
  Change(*workspace, WorkspaceAction::kSelectSpace, personal->id);
  const auto current = Change(*workspace, WorkspaceAction::kAddTab, {},
                              "https://example.org/current", "Current");
  const auto saved = Read(path);
  {
    auto recent = workspace->NewRecentTabs();
    const auto rows = recent.rows();
    Check(recent && rows.size() == 3 && rows[0].tab_id == current &&
              rows[1].tab_id == remote && rows[1].highlighted &&
              rows[1].title == "Caf\xC3\xA9 work page" &&
              rows[1].space_id == work && rows[1].space_title == "Work" &&
              rows[1].profile_id == profile && recent.Choice() == remote &&
              recent.Choice(old) == old,
          "First cycle must preview the next recent tab with its owning Space "
          "and profile");
    Check(recent.Advance() && recent.Choice() == old && recent.Advance() &&
              recent.Choice() == current && recent.Advance(true) &&
              recent.Choice() == old,
          "Cycling must wrap in both directions through the held order");
  }
  Check(
      Read(path) == saved &&
          Find(*workspace, WorkspaceRowKind::kTab, current)->selected(),
      "Preview, choice, and cancellation must not persist or select anything");

  auto recent = workspace->NewRecentTabs(true);
  Check(recent.Choice() == old && recent.Choice("bad").empty(),
        "An initial backward cycle must choose the last recent entry");
  const auto later = Change(*workspace, WorkspaceAction::kAddTab, {},
                            "https://example.org/later", "Later");
  Change(*workspace, WorkspaceAction::kRenameTab, remote, "Updated title");
  Check(recent.rows().size() == 3 &&
            recent.rows()[1].title == "Updated title" &&
            recent.Choice(later).empty(),
        "Held rows can refresh text while keeping their original membership");
  const auto before_close = Read(path);
  Check(
      recent.Choice() == old && Read(path) == before_close,
      "Asking which tab to close must leave a vetoed row and Workspace intact");
  Change(*workspace, WorkspaceAction::kCloseTab, old);
  Check(recent.RemoveClosedTab(old) && !recent.RemoveClosedTab(old) &&
            recent.Choice() == remote && recent.Choice(old).empty() &&
            Find(*workspace, WorkspaceRowKind::kTab, old).has_value(),
        "An approved pin reset must leave Workspace identity but leave the "
        "held snapshot");
  Change(*workspace, WorkspaceAction::kCloseTab, remote);
  Check(recent.Choice().empty() && recent.Choice(remote).empty(),
        "A stale highlight must not silently choose a different page");
  const auto refreshed = recent.rows();
  Check(refreshed.size() == 1 && refreshed[0].tab_id == current &&
            refreshed[0].highlighted && recent.Choice() == current,
        "Refreshing must prune missing tabs and expose the adjusted highlight");
  Change(*workspace, WorkspaceAction::kCloseTab, current);
  Check(!recent.Advance() && recent.rows().empty() && recent.Choice().empty(),
        "An exhausted held snapshot must not resnapshot newly opened tabs");
  auto orphaned = workspace->NewRecentTabs();
  Check(static_cast<bool>(orphaned),
        "A new switcher must include current Workspace tabs");
  workspace.reset();
  Check(!orphaned.Advance() && orphaned.rows().empty() &&
            orphaned.Choice().empty(),
        "A switcher must become inert when its owning Workspace closes");
}

void CheckBrowserPreferences(const std::filesystem::path& root) {
  using Preference = aven::desktop::BrowserPreference;
  const auto path = root / "browser-preferences.json";
  std::string error;
  auto workspace = Workspace::Open(path, error);
  Check(
      workspace &&
          workspace->GetBrowserPreference(Preference::kShowFullURL) == false &&
          workspace->GetBrowserPreference(Preference::kQuickViewShiftClick) ==
              true,
      "Absent browser preferences must use Swift defaults");
  const auto original = Read(path);
  Check(workspace->SetBrowserPreference(Preference::kShowFullURL, false) &&
            workspace->SetBrowserPreference(Preference::kQuickViewShiftClick,
                                            true) &&
            Read(path) == original &&
            original.find("\"preferences\"") == std::string::npos,
        "Writing effective defaults must keep an absent preferences object "
        "absent");
  workspace.reset();

  std::ofstream(path)
      << original.substr(0, original.size() - 1)
      << R"(,"preferences":{"restoreSession":false,"grain":0.25}})";
  workspace = Workspace::Open(path, error);
  Check(
      workspace &&
          workspace->GetBrowserPreference(Preference::kShowFullURL) == false &&
          workspace->GetBrowserPreference(Preference::kQuickViewShiftClick) ==
              true,
      "Older preference objects must inherit defaults for absent keys");
  Check(workspace->SetBrowserPreference(Preference::kShowFullURL, true) &&
            workspace->GetBrowserPreference(Preference::kQuickViewShiftClick) ==
                true &&
            workspace->SetBrowserPreference(Preference::kQuickViewShiftClick,
                                            false) &&
            workspace->GetBrowserPreference(Preference::kShowFullURL) == true,
        "The two preferences must change independently");
  Change(*workspace, WorkspaceAction::kSetSidebarPosition, {}, "right");
  const auto saved = Read(path);
  Check(saved.find("\"restoreSession\":false") != std::string::npos &&
            saved.find("\"grain\":0.25") != std::string::npos &&
            saved.find("\"preferences\"") == saved.rfind("\"preferences\""),
        "Updating browser preferences must preserve other fields and absent "
        "profile preferences");
  workspace.reset();
  workspace = Workspace::Open(path, error);
  Check(workspace &&
            workspace->GetBrowserPreference(Preference::kShowFullURL) == true &&
            workspace->GetBrowserPreference(Preference::kQuickViewShiftClick) ==
                false &&
            (Find(*workspace, WorkspaceRowKind::kSidebar)->flags &
             WorkspaceRow::kRight),
        "Browser preferences and independent sidebar position must survive "
        "reopen");
  const auto moved = root / "old-browser-preferences.json";
  std::filesystem::rename(path, moved);
  std::filesystem::create_directory(path);
  const auto failed =
      workspace->SetBrowserPreference(Preference::kShowFullURL, false);
  Check(failed.status == WorkspaceStatus::kInvalid && !failed.error.empty() &&
            workspace->GetBrowserPreference(Preference::kShowFullURL) == true &&
            Read(moved) == saved,
        "A failed preference save must preserve live and previous saved state");
  workspace.reset();

  const auto encoded = moved.u8string();
  const std::unique_ptr<void, decltype(&aven_core_workspace_close)> raw(
      aven_core_workspace_open(reinterpret_cast<const char*>(encoded.c_str()),
                               nullptr, nullptr),
      aven_core_workspace_close);
  Check(static_cast<bool>(raw),
        "Raw Workspace preference fixture did not open");
  int32_t value = 7;
  char* message = nullptr;
  const auto status = aven_core_workspace_set_browser_preference(
      raw.get(), AVEN_BROWSER_PREF_SHOW_FULL_URL, 2, &message);
  Check(status == AVEN_WORKSPACE_INVALID && message &&
            aven_core_workspace_get_browser_preference(raw.get(), -1, &value) ==
                AVEN_WORKSPACE_INVALID &&
            value == 7 &&
            aven_core_workspace_set_browser_preference(
                raw.get(), -1, 0, nullptr) == AVEN_WORKSPACE_INVALID &&
            Read(moved) == saved,
        "Unknown keys and nonbinary C values must fail without writing");
  aven_core_dispose_string(message);
}

void CheckArchive(const std::filesystem::path& root) {
  constexpr char personal[] = "F0000000-0000-0000-0000-000000000001";
  constexpr char work[] = "F0000000-0000-0000-0000-000000000002";
  constexpr char home[] = "F0000000-0000-0000-0000-000000000003";
  constexpr char ordinary[] = "F0000000-0000-0000-0000-000000000010";
  constexpr char explicit_binding[] = "F0000000-0000-0000-0000-000000000011";
  constexpr char fallback[] = "F0000000-0000-0000-0000-000000000012";
  constexpr char missing_space[] = "F0000000-0000-0000-0000-000000000013";
  constexpr char wrong_policy[] = "F0000000-0000-0000-0000-000000000014";
  constexpr char unsupported[] = "F0000000-0000-0000-0000-000000000015";
  constexpr char unrecognized[] = "F0000000-0000-0000-0000-000000000099";
  constexpr char original_tab[] = "F0000000-0000-0000-0000-000000000020";
  const auto path = root / "archive.json";
  std::ofstream(path) << R"json({
    "version": 1,
    "profiles": [
      {"id": "F0000000-0000-0000-0000-000000000001", "name": "Personal"},
      {"id": "F0000000-0000-0000-0000-000000000002", "name": "Work"}
    ],
    "spaces": [{
      "id": "F0000000-0000-0000-0000-000000000003", "name": "Home",
      "symbol": "house.fill", "profileID": "F0000000-0000-0000-0000-000000000001", "tabs": []
    }],
    "selectedSpaceID": "F0000000-0000-0000-0000-000000000003",
    "websiteProfiles": {"restricted.example": "F0000000-0000-0000-0000-000000000002"},
    "tabNavigation": ["F0000000-0000-0000-0000-000000000020",
      {"urls": ["https://old.example/", "https://archive.example/path?query=keep"], "selectedIndex": 1}],
    "archivedTabs": [
      {"id": "F0000000-0000-0000-0000-000000000010", "closedAt": 1,
        "spaceID": "F0000000-0000-0000-0000-000000000003", "profileID": "F0000000-0000-0000-0000-000000000001",
        "tab": {"id": "F0000000-0000-0000-0000-000000000020", "url": "https://archive.example/path?query=keep",
          "title": "Original Title", "pinned": false}},
      {"id": "F0000000-0000-0000-0000-000000000011", "closedAt": 2,
        "spaceID": "F0000000-0000-0000-0000-000000000003", "profileID": "F0000000-0000-0000-0000-000000000002",
        "tab": {"id": "F0000000-0000-0000-0000-000000000021", "url": "https://user:secret@explicit.example/",
          "profileID": "F0000000-0000-0000-0000-000000000002", "title": "Explicit", "pinned": false}},
      {"id": "F0000000-0000-0000-0000-000000000012", "closedAt": 3,
        "spaceID": "F0000000-0000-0000-0000-000000000003", "profileID": "F0000000-0000-0000-0000-000000000002",
        "tab": {"id": "F0000000-0000-0000-0000-000000000022", "url": "https://fallback.example/",
          "title": "Reassigned Space", "pinned": false}},
      {"id": "F0000000-0000-0000-0000-000000000013", "closedAt": 4,
        "spaceID": "F0000000-0000-0000-0000-000000000005", "profileID": "F0000000-0000-0000-0000-000000000002",
        "tab": {"id": "F0000000-0000-0000-0000-000000000023", "url": "https://removed.example/",
          "title": "Removed Space", "pinned": false}},
      {"id": "F0000000-0000-0000-0000-000000000014", "closedAt": 5,
        "spaceID": "F0000000-0000-0000-0000-000000000003", "profileID": "F0000000-0000-0000-0000-000000000001",
        "tab": {"id": "F0000000-0000-0000-0000-000000000024", "url": "https://restricted.example/",
          "title": "Changed Website Profile", "pinned": false}},
      {"id": "F0000000-0000-0000-0000-000000000015", "closedAt": 6,
        "spaceID": "F0000000-0000-0000-0000-000000000003", "profileID": "F0000000-0000-0000-0000-000000000001",
        "tab": {"id": "F0000000-0000-0000-0000-000000000025", "url": "about:blank",
          "title": "Unsupported Page", "pinned": false}}
    ]
  })json";
  std::string error;
  auto workspace = Workspace::Open(path, error);
  Check(workspace.has_value(), "Archive Workspace did not open");
  const auto rows = workspace->archive_rows();
  const auto matches = workspace->archive_rows("QUERY=KEEP", personal);
  Check(rows.size() == 6 && rows.front().id == unsupported &&
            !rows.front().restorable && rows[1].id == wrong_policy &&
            !rows[1].restorable && rows.back().id == ordinary &&
            rows.back().title == "Original Title" && rows.back().restorable &&
            rows.back().closed_at == 978307201.0 && matches.size() == 1 &&
            matches[0].id == ordinary && matches[0].host == "archive.example" &&
            matches[0].profile_id == personal &&
            workspace->archive_rows("original title", work).empty() &&
            workspace->archive_rows({}, work).size() == 3 &&
            workspace->archive_rows({}, unrecognized).empty(),
        "Archive must show stable newest rows, shared query matching and "
        "profile scope");

  const auto original = Read(path);
  const auto plan = workspace->PrepareArchiveRestore(ordinary);
  const auto bound_plan = workspace->PrepareArchiveRestore(explicit_binding);
  Check(plan && plan.profile_id == personal &&
            plan.url == "https://archive.example/path?query=keep" &&
            bound_plan && bound_plan.profile_id == work &&
            bound_plan.url == "https://explicit.example/" &&
            original.find("user:secret") == original.npos &&
            workspace->PrepareArchiveRestore(wrong_policy).status ==
                WorkspaceStatus::kUnsupported &&
            workspace->PrepareArchiveRestore(unsupported).status ==
                WorkspaceStatus::kUnsupported &&
            workspace->PrepareArchiveRestore(unrecognized).status ==
                WorkspaceStatus::kInvalid &&
            workspace->RestoreArchivedTab(ordinary, work).status ==
                WorkspaceStatus::kUnsupported &&
            workspace->RestoreArchivedTab(ordinary, unrecognized).status ==
                WorkspaceStatus::kInvalid &&
            workspace->RestoreArchivedTab(wrong_policy, work).status ==
                WorkspaceStatus::kUnsupported &&
            Read(path) == original,
        "Preparing or rejecting archive restoration must preserve the file");

  auto command = workspace->NewCommandBar(false);
  command.SetQuery("Original Title");
  const auto results = command.rows();
  const auto closed = std::find_if(
      results.begin(), results.end(),
      [](auto& row) { return row.kind == CommandBarRowKind::kClosedTab; });
  Check(closed != results.end(), "Archived tab missing from command results");
  const auto command_result = command.Submit(closed - results.begin());
  Check(
      command_result.kind == CommandBarSubmissionKind::kNavigate &&
          command_result.value == plan.url && Read(path) == original,
      "Command-bar closed result must navigate without consuming the archive");

  const auto previous = root / "archive-before-save.json";
  std::filesystem::rename(path, previous);
  std::filesystem::create_directory(path);
  const auto failure = workspace->RestoreArchivedTab(fallback, work);
  Check(!failure && !failure.error.empty() && Read(previous) == original &&
            workspace->archive_rows().size() == rows.size() &&
            Find(*workspace, WorkspaceRowKind::kSpace)->selected() &&
            !Find(*workspace, WorkspaceRowKind::kTab),
        "A rejected save must leave the archive and selection intact");
  std::filesystem::remove(path);
  std::filesystem::rename(previous, path);

  const auto restored = workspace->RestoreArchivedTab(ordinary, personal);
  Check(restored && restored.id != original_tab && restored.id != ordinary,
        "Restoring the archive must issue a fresh live tab UUID");
  const auto tab = Find(*workspace, WorkspaceRowKind::kTab, restored.id);
  const auto saved = Read(path);
  Check(tab && tab->selected() && tab->container_id == home &&
            tab->profile_id == personal && tab->url == plan.url &&
            tab->title == "Original Title" &&
            saved.find("old.example") != saved.npos &&
            saved.find(original_tab) == saved.npos &&
            workspace->RestoreArchivedTab(ordinary, personal).status ==
                WorkspaceStatus::kInvalid,
        "Origin selection and saved navigation must transfer once");
  const auto bound = workspace->RestoreArchivedTab(explicit_binding, work);
  const auto bound_tab = Find(*workspace, WorkspaceRowKind::kTab, bound.id);
  Check(bound && bound_tab && bound_tab->container_id == home &&
            bound_tab->profile_id == work && bound_tab->selected(),
        "An explicit effective profile can restore in the original Space");
  const auto moved = workspace->RestoreArchivedTab(fallback, work);
  const auto moved_tab = Find(*workspace, WorkspaceRowKind::kTab, moved.id);
  Check(moved && moved_tab && moved_tab->container_id != home,
        "Restore must create a Space when the origin now has another profile");
  const auto work_space = moved_tab->container_id;
  const auto target = Find(*workspace, WorkspaceRowKind::kSpace, work_space);
  Check(target && target->title == "Restored Tabs" && target->selected() &&
            target->profile_id == work,
        "Fallback must select a newly persisted Space under the original "
        "profile");
  const auto reused = workspace->RestoreArchivedTab(missing_space, work);
  const auto reused_tab = Find(*workspace, WorkspaceRowKind::kTab, reused.id);
  Check(reused && reused_tab && reused_tab->selected() &&
            reused_tab->container_id == work_space,
        "A missing origin Space must reuse a matching-profile Space");
  Change(*workspace, WorkspaceAction::kPinTab, reused.id);
  Change(*workspace, WorkspaceAction::kCloseTab, reused.id);
  Check(workspace->archive_rows().size() == 2 &&
            Find(*workspace, WorkspaceRowKind::kTab, reused.id),
        "Resetting a pin must leave the Archive untouched");
  workspace.reset();
  workspace = Workspace::Open(path, error);
  Check(workspace && workspace->archive_rows().size() == 2 &&
            Find(*workspace, WorkspaceRowKind::kTab, restored.id) &&
            Find(*workspace, WorkspaceRowKind::kSpace, work_space)->selected(),
        "Restored identities, Space selection and disabled rows must reload");
}

void CheckOrdinaryTabReorder(const std::filesystem::path& root) {
  constexpr char kSpace[] = "AB000000-0000-0000-0000-000000000003";
  constexpr char kOtherSpace[] = "AB000000-0000-0000-0000-000000000004";
  constexpr char kWork[] = "AB000000-0000-0000-0000-000000000002";
  constexpr char kA[] = "AB000000-0000-0000-0000-000000000005";
  constexpr char kPin[] = "AB000000-0000-0000-0000-000000000006";
  constexpr char kB[] = "AB000000-0000-0000-0000-000000000007";
  constexpr char kC[] = "AB000000-0000-0000-0000-000000000008";
  constexpr char kSplitAnchor[] = "AB000000-0000-0000-0000-000000000009";
  constexpr char kSplitMember[] = "AB000000-0000-0000-0000-00000000000A";
  constexpr char kEssential[] = "AB000000-0000-0000-0000-00000000000B";
  constexpr char kStale[] = "AB000000-0000-0000-0000-00000000000D";
  constexpr char kPage[] = "AB000000-0000-0000-0000-00000000000E";
  constexpr char kForeignTab[] = "AB000000-0000-0000-0000-00000000000F";
  constexpr char kLast[] = "AB000000-0000-0000-0000-000000000010";
  const auto path = root / "ordinary-tab-reorder.json";
  std::ofstream(path) << R"json({
    "version":1,
    "profiles":[
      {"id":"AB000000-0000-0000-0000-000000000001","name":"Personal"},
      {"id":"AB000000-0000-0000-0000-000000000002","name":"Work"}],
    "spaces":[
      {"id":"AB000000-0000-0000-0000-000000000003","name":"Personal","symbol":"house.fill",
       "profileID":"AB000000-0000-0000-0000-000000000001",
       "selectedTabID":"AB000000-0000-0000-0000-000000000005",
       "tabs":[
         {"id":"AB000000-0000-0000-0000-000000000005","url":"https://example.org/a","title":"A",
          "pinned":false,"essential":false,"pinnedTitle":"Legacy saved title",
          "profileID":"AB000000-0000-0000-0000-000000000002"},
         {"id":"AB000000-0000-0000-0000-000000000006","url":"https://example.org/pin","title":"Pin","pinned":true},
         {"id":"AB000000-0000-0000-0000-000000000007","url":"https://example.org/b","title":"B","pinned":false},
         {"id":"AB000000-0000-0000-0000-000000000008","url":"https://example.org/c","title":"C","pinned":false,
          "profileID":"AB000000-0000-0000-0000-000000000002"},
         {"id":"AB000000-0000-0000-0000-000000000009","url":"https://example.org/left","title":"Left","pinned":false},
         {"id":"AB000000-0000-0000-0000-00000000000A","url":"https://example.org/right","title":"Right","pinned":false},
         {"id":"AB000000-0000-0000-0000-00000000000B","url":"https://example.org/star","title":"Star","pinned":true,"essential":true},
         {"id":"AB000000-0000-0000-0000-000000000010","url":"https://example.org/last","title":"Last","pinned":false}],
       "splits":[{"id":"AB000000-0000-0000-0000-00000000000C","layout":"sideBySide",
         "anchor":"AB000000-0000-0000-0000-000000000009",
         "tabIDs":["AB000000-0000-0000-0000-000000000009","AB000000-0000-0000-0000-00000000000A"]}]},
      {"id":"AB000000-0000-0000-0000-000000000004","name":"Work","symbol":"briefcase.fill",
       "profileID":"AB000000-0000-0000-0000-000000000002","tabs":[
         {"id":"AB000000-0000-0000-0000-00000000000F","url":"https://example.org/work","title":"Work","pinned":false}]}],
    "selectedSpaceID":"AB000000-0000-0000-0000-000000000003"
  })json";

  using Owner = std::unique_ptr<void, decltype(&aven_core_workspace_close)>;
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  using String = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  const auto raw = path.u8string();
  const auto open = [&] {
    return Owner(
        aven_core_workspace_open(reinterpret_cast<const char*>(raw.c_str()),
                                 nullptr, nullptr),
        aven_core_workspace_close);
  };
  auto owner = open();
  Check(owner != nullptr, "Ordinary reorder Workspace did not open");
  const auto reorder = [&](const char* space, const char* tab,
                           const char* anchor, int32_t after,
                           int32_t expected) {
    char* message = nullptr;
    const auto status = aven_core_workspace_reorder_ordinary_tab(
        owner.get(), space, tab, anchor, after, &message);
    const String error(message, aven_core_dispose_string);
    Check(status == expected && bool(error) == (expected != AVEN_WORKSPACE_OK),
          "Unexpected reorder status or error ownership");
  };
  const auto check_rows = [&](const std::vector<std::string>& expected) {
    struct Projection {
      std::vector<std::string> order;
      std::string space, selected, profile;
    } projection;
    aven_core_workspace_visit(owner.get(), &projection,
                              [](void* context, int32_t kind, const char* id,
                                 const char*, const char* profile, const char*,
                                 const char*, const char*, uint32_t flags) {
                                auto& result =
                                    *static_cast<Projection*>(context);
                                if (kind == AVEN_WORKSPACE_REGULAR)
                                  result.order.emplace_back(id);
                                if (flags & AVEN_WORKSPACE_SELECTED) {
                                  if (kind == AVEN_WORKSPACE_SPACE)
                                    result.space = id;
                                  if (kind == AVEN_WORKSPACE_TAB) {
                                    result.selected = id;
                                    result.profile = profile;
                                  }
                                }
                              });
    Check(projection.order == expected && projection.space == kSpace &&
              projection.selected == kA && projection.profile == kWork,
          "Reorder must preserve selection, profile, and projected row IDs");
  };
  const std::vector<std::string> initial{kA, kB, kC, kSplitAnchor, kLast};
  const std::vector<std::string> moved{kB, kC, kA, kSplitAnchor, kLast};
  check_rows(initial);
  const auto original = Read(path);
  reorder(kOtherSpace, kA, kB, 0, AVEN_WORKSPACE_INVALID);
  reorder(kSpace, kForeignTab, kB, 0, AVEN_WORKSPACE_INVALID);
  reorder(kSpace, kA, kForeignTab, 1, AVEN_WORKSPACE_INVALID);
  reorder(kSpace, kStale, kB, 0, AVEN_WORKSPACE_INVALID);
  reorder(kSpace, kA, kStale, 1, AVEN_WORKSPACE_INVALID);
  reorder(kSpace, nullptr, kB, 0, AVEN_WORKSPACE_INVALID);
  reorder(kSpace, kA, "bad", 1, AVEN_WORKSPACE_INVALID);
  reorder(kSpace, kA, kA, 0, AVEN_WORKSPACE_INVALID);
  reorder(kSpace, kA, kB, 2, AVEN_WORKSPACE_INVALID);
  reorder(kSpace, kPin, kB, 0, AVEN_WORKSPACE_INVALID);
  reorder(kSpace, kA, kEssential, 1, AVEN_WORKSPACE_INVALID);
  reorder(kSpace, kA, kSplitAnchor, 1, AVEN_WORKSPACE_INVALID);
  reorder(kSpace, kSplitMember, kB, 0, AVEN_WORKSPACE_INVALID);
  Check(Read(path) == original, "Invalid drops must not change saved bytes");

  Child child(aven_core_regular_window_open(owner.get(), nullptr),
              aven_core_regular_window_close);
  Check(child && aven_core_regular_window_select(child.get(),
                                                 AVEN_WORKSPACE_SELECT_TAB, kB,
                                                 nullptr) == AVEN_WORKSPACE_OK,
        "Expected independent child selection");
  const auto child_selected = Read(path);
  int32_t lease_status = AVEN_WORKSPACE_INVALID;
  const String lease(aven_core_regular_window_begin_tab_close(
                         child.get(), kB, kPage, &lease_status, nullptr),
                     aven_core_dispose_string);
  Check(lease && lease_status == AVEN_WORKSPACE_OK,
        "Expected child close lease");
  reorder(kSpace, kB, kC, 1, AVEN_WORKSPACE_BUSY);
  reorder(kSpace, kC, kB, 0, AVEN_WORKSPACE_BUSY);
  Check(aven_core_regular_window_finish_tab_close(
            child.get(), kB, kPage, lease.get(), false, nullptr) ==
                AVEN_WORKSPACE_OK &&
            Read(path) == child_selected,
        "Rejected drops must preserve saved bytes and the child's lease");

  std::unique_ptr<void, decltype(&aven_core_command_close)> command(
      aven_core_command_open(owner.get(), true), aven_core_command_close);
  Check(command != nullptr, "Expected a command session before reordering");
  aven_core_command_set_query(command.get(), "");
  struct CommandRow {
    std::string id;
    size_t index = 0;
    std::optional<size_t> matching;
  } shown{kC, 0, std::nullopt};
  aven_core_command_visit(
      command.get(), &shown,
      [](void* context, int32_t kind, const char* id, const char*, const char*,
         const char*, int32_t, int32_t enabled) {
        auto& row = *static_cast<CommandRow*>(context);
        if (kind == AVEN_COMMAND_OPEN_TAB && enabled && row.id == id)
          row.matching = row.index;
        ++row.index;
      });
  Check(shown.matching.has_value(), "Expected an eligible shown command row");
  const auto check_command = [&] {
    int32_t kind = AVEN_COMMAND_NONE;
    const String result(
        aven_core_command_submit(command.get(), *shown.matching, false, &kind),
        aven_core_dispose_string);
    Check(result && shown.id == result.get() && kind == AVEN_COMMAND_SELECT_TAB,
          "Unchanged Workspace order must preserve the shown command row");
  };

  const auto backup = root / "ordinary-tab-reorder-before-save.json";
  std::filesystem::rename(path, backup);
  std::filesystem::create_directory(path);
  reorder(kSpace, kA, kB, 0, AVEN_WORKSPACE_OK);
  reorder(kSpace, kB, kA, 1, AVEN_WORKSPACE_OK);
  reorder(kSpace, kA, kC, 1, AVEN_WORKSPACE_INVALID);
  check_rows(initial);
  check_command();
  Check(Read(backup) == child_selected,
        "Equivalent and denied moves must leave the saved bytes unchanged");
  command.reset();
  std::filesystem::remove(path);
  std::filesystem::rename(backup, path);

  reorder(kSpace, kA, kC, 1, AVEN_WORKSPACE_OK);
  check_rows(moved);
  char* child_space = nullptr;
  char* child_tab = nullptr;
  const auto child_status =
      aven_core_regular_window_selection(child.get(), &child_space, &child_tab);
  const String other_space(child_space, aven_core_dispose_string);
  const String other_tab(child_tab, aven_core_dispose_string);
  Check(child_status == AVEN_WORKSPACE_OK && other_space && other_tab &&
            std::string_view(other_space.get()) == kSpace &&
            std::string_view(other_tab.get()) == kB &&
            Read(path).find("Legacy saved title") != std::string::npos,
        "Committed order must preserve child selection and moved metadata");
  child.reset();
  owner.reset();
  owner = open();
  Check(owner != nullptr, "Reordered Workspace did not reopen");
  check_rows(moved);
  reorder(kSpace, kA, kLast, 1, AVEN_WORKSPACE_OK);
  check_rows({kB, kC, kSplitAnchor, kLast, kA});
  reorder(kSpace, kA, kB, 0, AVEN_WORKSPACE_OK);
  check_rows(initial);
}

void CheckPrimaryWindowPlacement(const std::filesystem::path& root) {
  const auto path = root / "primary-placement.json";
  std::string error;
  auto workspace = Workspace::Open(path, error);
  Check(workspace.has_value(), "Placement Workspace did not open");
  const auto space = Find(*workspace, WorkspaceRowKind::kSpace);
  Check(space && space->selected(), "Placement Workspace lacks a Space");
  const auto target = Change(*workspace, WorkspaceAction::kAddTab, {},
                             "https://example.org/target", "Layout target");
  const auto selected = Change(*workspace, WorkspaceAction::kAddTab, {},
                               "https://example.org/current", "Current");
  const auto original = Read(path);
  workspace.reset();

  using WorkspaceHandle =
      std::unique_ptr<void, decltype(&aven_core_workspace_close)>;
  const auto open = [](const std::filesystem::path& path) {
    const auto encoded = path.u8string();
    return WorkspaceHandle(
        aven_core_workspace_open(reinterpret_cast<const char*>(encoded.c_str()),
                                 nullptr, nullptr),
        aven_core_workspace_close);
  };
  using Placement = std::array<double, 4>;
  constexpr Placement untouched{-1, -2, -3, -4};
  const auto read = [&](void* owner, int32_t expected) {
    Placement values = untouched;
    Check(
        aven_core_workspace_get_primary_window_placement(
            owner, &values[0], &values[1], &values[2], &values[3]) == expected,
        "Unexpected saved placement status");
    return values;
  };
  const auto save = [](void* owner, Placement values, int32_t expected) {
    char* message = nullptr;
    const auto status = aven_core_workspace_set_primary_window_placement(
        owner, values[0], values[1], values[2], values[3], &message);
    const bool received_error = message != nullptr;
    aven_core_dispose_string(message);
    Check(
        status == expected && received_error == (expected != AVEN_WORKSPACE_OK),
        "Unexpected placement save status or error ownership");
  };
  auto owner = open(path);
  Check(owner && read(owner.get(), AVEN_WORKSPACE_UNSUPPORTED) == untouched &&
            read(nullptr, AVEN_WORKSPACE_INVALID) == untouched &&
            Read(path) == original,
        "Missing placement must leave the outputs and Workspace untouched");

  const std::unique_ptr<void, decltype(&aven_core_command_close)> command(
      aven_core_command_open(owner.get(), true), aven_core_command_close);
  Check(command != nullptr, "Expected a scoped command session");
  aven_core_command_set_query(command.get(), "");
  std::string shown_tab;
  aven_core_command_visit(
      command.get(), &shown_tab,
      [](void* context, int32_t kind, const char* id, const char*, const char*,
         const char*, int32_t, int32_t) {
        if (kind == AVEN_COMMAND_OPEN_TAB)
          *static_cast<std::string*>(context) = id;
      });
  Check(shown_tab == target, "Expected the original ranked open-tab row");
  const auto check_command = [&] {
    int32_t submission = AVEN_COMMAND_NONE;
    const std::unique_ptr<char, decltype(&aven_core_dispose_string)> result(
        aven_core_command_submit(command.get(), 0, false, &submission),
        aven_core_dispose_string);
    Check(result && submission == AVEN_COMMAND_SELECT_TAB &&
              result.get() == target,
          "Placement must preserve the shown command row and context");
  };

  const Placement first{-128.5, 40.25, 900, 720};
  const Placement second{110, 72, 970, 740};
  const double infinity = std::numeric_limits<double>::infinity();
  const double nan = std::numeric_limits<double>::quiet_NaN();
  const double largest = std::numeric_limits<double>::max();
  for (const auto& invalid :
       {Placement{nan, 0, 800, 800}, Placement{0, 0, 800, infinity},
        Placement{0, 0, 800, 0}, Placement{0, 0, -1, 800},
        Placement{largest, 0, largest, 800}, Placement{largest, 0, 800, 800}}) {
    save(owner.get(), invalid, AVEN_WORKSPACE_INVALID);
  }
  Check(Read(path) == original &&
            read(owner.get(), AVEN_WORKSPACE_UNSUPPORTED) == untouched,
        "Unusable placement must not write or replace in-memory state");

  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  Child child(aven_core_regular_window_open(owner.get(), nullptr),
              aven_core_regular_window_close);
  Check(child != nullptr, "Expected a child to own a pending close check");
  constexpr char page[] = "D2000000-0000-0000-0000-000000000001";
  int32_t lease_status = AVEN_WORKSPACE_INVALID;
  const std::unique_ptr<char, decltype(&aven_core_dispose_string)> lease(
      aven_core_regular_window_begin_tab_close(child.get(), target.c_str(),
                                               page, &lease_status, nullptr),
      aven_core_dispose_string);
  Check(lease && lease_status == AVEN_WORKSPACE_OK, "Expected a tab lease");
  save(owner.get(), first, AVEN_WORKSPACE_OK);
  Check(read(owner.get(), AVEN_WORKSPACE_OK) == first,
        "An absent restore preference must allow a normal placement save");
  Check(aven_core_regular_window_finish_tab_close(child.get(), target.c_str(),
                                                  page, lease.get(), false,
                                                  nullptr) == AVEN_WORKSPACE_OK,
        "Geometry saves must preserve an existing page lease");
  child.reset();
  check_command();

  const auto saved = Read(path);
  Check(saved.find("\"primaryWindowFrame\"") != std::string::npos &&
            saved.find("\"regularWindowStates\"") == std::string::npos &&
            saved.find("\"primaryWindowHidden\"") == std::string::npos &&
            saved.find("\"tabNavigation\"") == std::string::npos,
        "Saving primary geometry must not create extra restore records");
  const auto backup = root / "primary-placement-before-save.json";
  std::filesystem::rename(path, backup);
  std::filesystem::create_directory(path);
  save(owner.get(), first, AVEN_WORKSPACE_OK);
  save(owner.get(), second, AVEN_WORKSPACE_INVALID);
  check_command();
  Check(
      Read(backup) == saved && read(owner.get(), AVEN_WORKSPACE_OK) == first,
      "Identical placement must skip storage and a failed save must roll back");
  std::filesystem::remove(path);
  std::filesystem::rename(backup, path);
  save(owner.get(), second, AVEN_WORKSPACE_OK);
  owner.reset();
  owner = open(path);
  Check(owner && read(owner.get(), AVEN_WORKSPACE_OK) == second,
        "The retried placement must survive reopening the Workspace");
  owner.reset();
  workspace = Workspace::Open(path, error);
  const auto reopened = workspace
                            ? Find(*workspace, WorkspaceRowKind::kTab, selected)
                            : std::nullopt;
  Check(reopened && reopened->selected() &&
            reopened->container_id == space->id &&
            reopened->profile_id == space->profile_id,
        "The selected tab, Space and profile must survive placement writes");

  const auto disabled_path = root / "placement-restore-disabled.json";
  const auto disabled =
      std::string("{\"preferences\":{\"restoreSession\":false},") +
      saved.substr(1);
  std::ofstream(disabled_path) << disabled;
  owner = open(disabled_path);
  Check(owner && read(owner.get(), AVEN_WORKSPACE_UNSUPPORTED) == untouched,
        "Disabled restore must keep the saved placement unavailable");
  save(owner.get(), second, AVEN_WORKSPACE_UNSUPPORTED);
  Check(Read(disabled_path) == disabled,
        "Disabled restore must leave its saved placement bytes alone");

  const auto invalid_path = root / "placement-restore-invalid.json";
  const auto invalid = std::string("{\"primaryWindowFrame\":[[0,0],[0,800]],") +
                       original.substr(1);
  std::ofstream(invalid_path) << invalid;
  owner = open(invalid_path);
  Check(
      owner && read(owner.get(), AVEN_WORKSPACE_INVALID) == untouched &&
          Read(invalid_path) == invalid,
      "An unusable saved placement must be ignored without altering the file");
}

void CheckRegularWindowSelection(const std::filesystem::path& root) {
  const auto path = root / "regular-child.json";
  std::string error;
  auto workspace = Workspace::Open(path, error);
  Check(workspace.has_value(), "Regular Workspace did not open");
  const auto home = Find(*workspace, WorkspaceRowKind::kSpace)->id;
  const auto home_tab = Change(*workspace, WorkspaceAction::kAddTab, {},
                               "https://example.org/home", "Home");
  const auto work = Change(*workspace, WorkspaceAction::kAddSpace, {}, "Work");
  const auto work_tab = Change(*workspace, WorkspaceAction::kAddTab, {},
                               "https://example.org/work", "Work");
  Change(*workspace, WorkspaceAction::kSelectSpace, home);
  workspace.reset();

  const auto encoded = path.u8string();
  using WorkspaceHandle =
      std::unique_ptr<void, decltype(&aven_core_workspace_close)>;
  WorkspaceHandle primary(
      aven_core_workspace_open(reinterpret_cast<const char*>(encoded.c_str()),
                               nullptr, nullptr),
      aven_core_workspace_close);
  Check(primary != nullptr, "Primary C Workspace did not reopen");
  using ChildHandle =
      std::unique_ptr<AvenCoreRegularWindow,
                      decltype(&aven_core_regular_window_close)>;
  using OwnedString =
      std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  auto selection = [](AvenCoreRegularWindowHandle child, const char* space_id,
                      const char* tab_id) {
    char* space = nullptr;
    char* tab = nullptr;
    const auto status = aven_core_regular_window_selection(child, &space, &tab);
    const OwnedString owned_space(space, aven_core_dispose_string);
    const OwnedString owned_tab(tab, aven_core_dispose_string);
    Check(status == (space_id ? AVEN_WORKSPACE_OK : AVEN_WORKSPACE_INVALID) &&
              (space_id ? space && std::string_view(space) == space_id
                        : !space) &&
              (tab_id ? tab && std::string_view(tab) == tab_id : !tab),
          "Expected the child to expose its own active Space and tab");
  };
  const auto initial = Read(path);
  ChildHandle child(aven_core_regular_window_open(primary.get(), nullptr),
                    aven_core_regular_window_close);
  Check(child != nullptr, "Opening a regular child failed");
  selection(child.get(), home.c_str(), nullptr);
  Check(Read(path) == initial,
        "Opening a child must not rewrite the Workspace");

  const auto other_path = (root / "other-owner.json").u8string();
  const WorkspaceHandle other(
      aven_core_workspace_open(
          reinterpret_cast<const char*>(other_path.c_str()), nullptr, nullptr),
      aven_core_workspace_close);
  Check(other && !aven_core_regular_window_open(other.get(), child.get()) &&
            Read(path) == initial,
        "A child handle cannot source a window in a separate Workspace");
  Check(aven_core_regular_window_select(
            child.get(), AVEN_WORKSPACE_SELECT_SPACE, home.c_str(), nullptr) ==
                AVEN_WORKSPACE_OK &&
            aven_core_regular_window_select(
                child.get(), AVEN_WORKSPACE_SELECT_TAB, "bad", nullptr) ==
                AVEN_WORKSPACE_INVALID &&
            aven_core_regular_window_select(
                child.get(), AVEN_WORKSPACE_CLOSE_TAB, home_tab.c_str(),
                nullptr) == AVEN_WORKSPACE_INVALID &&
            Read(path) == initial,
        "No-op, invalid, and unrelated child actions must not write");

  const auto backup = root / "regular-child-before-save.json";
  std::filesystem::rename(path, backup);
  std::filesystem::create_directory(path);
  Check(aven_core_regular_window_select(
            child.get(), AVEN_WORKSPACE_SELECT_SPACE, work.c_str(), nullptr) ==
            AVEN_WORKSPACE_OK,
        "Child-only Space selection must succeed without disk access");
  selection(child.get(), work.c_str(), nullptr);
  char* error_message = nullptr;
  const auto failed = aven_core_regular_window_select(
      child.get(), AVEN_WORKSPACE_SELECT_TAB, work_tab.c_str(), &error_message);
  const OwnedString owned_error(error_message, aven_core_dispose_string);
  Check(failed != AVEN_WORKSPACE_OK && owned_error && Read(backup) == initial,
        "Failed recency save must leave the child and prior file intact");
  selection(child.get(), work.c_str(), nullptr);
  std::filesystem::remove(path);
  std::filesystem::rename(backup, path);

  ChildHandle sibling(aven_core_regular_window_open(primary.get(), child.get()),
                      aven_core_regular_window_close);
  Check(sibling != nullptr, "Opening a child from the active child failed");
  selection(sibling.get(), work.c_str(), nullptr);
  Check(aven_core_regular_window_select(child.get(), AVEN_WORKSPACE_SELECT_TAB,
                                        work_tab.c_str(),
                                        nullptr) == AVEN_WORKSPACE_OK &&
            Read(path) != initial,
        "Child tab activation must persist shared recency");
  selection(child.get(), work.c_str(), work_tab.c_str());
  selection(sibling.get(), work.c_str(), nullptr);
  child.reset();
  selection(sibling.get(), work.c_str(), nullptr);

  const auto saved = Read(path);
  primary.reset();
  selection(sibling.get(), nullptr, nullptr);
  Check(aven_core_regular_window_select(
            sibling.get(), AVEN_WORKSPACE_SELECT_TAB, home_tab.c_str(),
            nullptr) == AVEN_WORKSPACE_INVALID &&
            Read(path) == saved,
        "A child must become inert after the Workspace owner releases it");
  workspace = Workspace::Open(path, error);
  Check(
      workspace &&
          Find(*workspace, WorkspaceRowKind::kSpace, home)->selected() &&
          Find(*workspace, WorkspaceRowKind::kTab, home_tab)->selected() &&
          Find(*workspace, WorkspaceRowKind::kTab, work_tab)->selected(),
      "Primary selection and per-Space selections must survive child changes");
}

void CheckRegularWindowNavigation(const std::filesystem::path& root) {
  const auto path = root / "regular-navigation.json";
  std::string error;
  auto workspace = Workspace::Open(path, error);
  Check(workspace.has_value(), "Regular navigation Workspace did not open");
  const auto home = Find(*workspace, WorkspaceRowKind::kSpace);
  const auto home_tab = Change(*workspace, WorkspaceAction::kAddTab, {},
                               "https://example.org/home", "Home page");
  const auto work_profile =
      Change(*workspace, WorkspaceAction::kAddProfile, {}, "Work");
  const auto work =
      Change(*workspace, WorkspaceAction::kAddSpace, work_profile, "Work");
  const auto first = Change(*workspace, WorkspaceAction::kAddTab, {},
                            "https://example.org/split-a", "First pane");
  const auto second = Change(*workspace, WorkspaceAction::kAddTab, {},
                             "https://example.org/split-b", "Second pane");
  Change(*workspace, WorkspaceAction::kAddTabToSplit, second, first);
  const auto other =
      Change(*workspace, WorkspaceAction::kAddSpace, work_profile, "Research");
  Change(*workspace, WorkspaceAction::kSelectSpace, home->id);
  workspace.reset();

  const auto encoded = path.u8string();
  std::unique_ptr<void, decltype(&aven_core_workspace_close)> primary(
      aven_core_workspace_open(reinterpret_cast<const char*>(encoded.c_str()),
                               nullptr, nullptr),
      aven_core_workspace_close);
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  using Command = std::unique_ptr<void, decltype(&aven_core_command_close)>;
  using String = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  Child child(aven_core_regular_window_open(primary.get(), nullptr),
              aven_core_regular_window_close);
  const Child sibling(aven_core_regular_window_open(primary.get(), nullptr),
                      aven_core_regular_window_close);
  Check(primary && child && sibling, "Three independent sessions must open");
  const auto select = [](AvenCoreRegularWindowHandle child, int32_t action,
                         const std::string& id) {
    return aven_core_regular_window_select(child, action, id.c_str(),
                                           nullptr) == AVEN_WORKSPACE_OK;
  };
  Check(select(child.get(), AVEN_WORKSPACE_SELECT_SPACE, work) &&
            select(child.get(), AVEN_WORKSPACE_SELECT_TAB, first),
        "Child must focus a visible split member without selecting it in the "
        "primary");
  struct RowProjection {
    std::string space;
    std::string selected;
    std::vector<std::string> split;
  } child_rows;
  aven_core_regular_window_visit(
      child.get(), &child_rows,
      [](void* context, int32_t kind, const char* id, const char*, const char*,
         const char*, const char*, const char*, uint32_t flags) {
        auto& rows = *static_cast<RowProjection*>(context);
        if (kind == AVEN_WORKSPACE_SPACE && flags & AVEN_WORKSPACE_SELECTED)
          rows.space = id;
        if (kind == AVEN_WORKSPACE_TAB && flags & AVEN_WORKSPACE_SELECTED)
          rows.selected = id;
      });
  aven_core_regular_window_visit_splits(
      child.get(), &child_rows,
      [](void* context, const char*, const char*, int32_t, const char* selected,
         const char* pane, int32_t index) {
        auto& rows = *static_cast<RowProjection*>(context);
        Check(selected == rows.selected &&
                  index == static_cast<int32_t>(rows.split.size()),
              "Split callback must expose child pane focus and order");
        rows.split.emplace_back(pane);
      });
  Check(child_rows.space == work && child_rows.selected == first &&
            child_rows.split == std::vector<std::string>{first, second},
        "Child rows and split projection must use the child's selection");

  constexpr char address[] = "https://example.org/new";
  const auto check = [&](const std::string& profile, const char* tab) {
    return aven_core_regular_window_check_navigation_profile(
        child.get(), address, profile.c_str(), tab);
  };
  Check(check(work_profile, nullptr) == AVEN_NAVIGATION_PROFILE_ALLOWED &&
            check(home->profile_id, nullptr) ==
                AVEN_NAVIGATION_PROFILE_MISMATCH &&
            check(home->profile_id, home_tab.c_str()) ==
                AVEN_NAVIGATION_PROFILE_ALLOWED &&
            check(home->profile_id, first.c_str()) ==
                AVEN_NAVIGATION_PROFILE_MISMATCH,
        "New navigation must use the child's Space while callbacks use their "
        "exact tab profile");

  const Command command(aven_core_regular_window_command_open(child.get(), 0),
                        aven_core_command_close);
  const Command edit(aven_core_regular_window_command_open(child.get(), 1),
                     aven_core_command_close);
  Check(command && edit, "Child must open both command modes");
  char* edit_profile = nullptr;
  char* edit_query = nullptr;
  const String edit_token(
      aven_core_command_begin_history(edit.get(), &edit_profile, &edit_query),
      aven_core_dispose_string);
  const String owned_edit_profile(edit_profile, aven_core_dispose_string);
  const String owned_edit_query(edit_query, aven_core_dispose_string);
  Check(
      edit_token && owned_edit_profile && owned_edit_query &&
          edit_profile == work_profile &&
          std::string_view(edit_query) == "https://example.org/split-a",
      "Edit command must prefill the child's focused tab and use its profile");

  const auto visit = [](AvenCoreCommandBarHandle bar) {
    int rows = 0;
    aven_core_command_visit(
        bar, &rows,
        [](void* ctx, int32_t, const char*, const char*, const char*,
           const char*, int32_t, int32_t) { ++*static_cast<int*>(ctx); });
    return rows;
  };
  const auto submit = [](AvenCoreCommandBarHandle bar, int32_t expected) {
    int32_t kind = -1;
    const String submission(aven_core_command_submit(bar, -1, 0, &kind),
                            aven_core_dispose_string);
    Check(kind == expected &&
              static_cast<bool>(submission) == (expected != AVEN_COMMAND_NONE),
          "Child command result generation is incorrect");
    return submission ? std::string(submission.get()) : std::string();
  };
  const auto saved = Read(path);
  aven_core_command_set_query(command.get(), address);
  Check(visit(command.get()) > 0 &&
            select(sibling.get(), AVEN_WORKSPACE_SELECT_SPACE, other) &&
            submit(command.get(), AVEN_COMMAND_NAVIGATE) == address &&
            Read(path) == saved,
        "A sibling's local Space switch must preserve displayed results "
        "without writing");
  Check(
      select(child.get(), AVEN_WORKSPACE_SELECT_SPACE, other) &&
          select(child.get(), AVEN_WORKSPACE_SELECT_SPACE, work),
      "Changing child Space and returning must invalidate its earlier results");
  submit(command.get(), AVEN_COMMAND_NONE);
  Check(aven_core_command_finish_history(edit.get(), edit_token.get(),
                                         edit_profile, nullptr, nullptr,
                                         nullptr, 0) == 0,
        "History from an old child context must remain stale after return");

  const auto apply = [&](int32_t action, const std::string& id, const char* url,
                         const char* title, const std::string& profile,
                         int32_t expected) {
    int32_t status = -1;
    char* error = nullptr;
    const String value(
        aven_core_regular_window_apply(child.get(), action, id.c_str(), url,
                                       title, profile.c_str(), &status, &error),
        aven_core_dispose_string);
    const String message(error, aven_core_dispose_string);
    Check(status == expected &&
              static_cast<bool>(message) == (expected != AVEN_WORKSPACE_OK),
          "Child Workspace navigation status is incorrect");
    return value ? std::string(value.get()) : std::string();
  };
  apply(AVEN_WORKSPACE_ADD_TAB, other, address, "Wrong Space", work_profile,
        AVEN_WORKSPACE_INVALID);
  apply(AVEN_WORKSPACE_ADD_TAB, work, address, "Wrong profile",
        home->profile_id, AVEN_WORKSPACE_UNSUPPORTED);
  apply(AVEN_WORKSPACE_UPDATE_TAB, first, address, "Wrong update",
        home->profile_id, AVEN_WORKSPACE_UNSUPPORTED);
  apply(AVEN_WORKSPACE_CLOSE_TAB, first, nullptr, nullptr, work_profile,
        AVEN_WORKSPACE_INVALID);
  Check(Read(path) == saved && visit(command.get()) > 0,
        "Denied navigation must preserve state and saved file");
  Check(select(sibling.get(), AVEN_WORKSPACE_SELECT_SPACE, work),
        "Sibling must reopen the same Space to observe shared updates");
  const Command observing(
      aven_core_regular_window_command_open(sibling.get(), 0),
      aven_core_command_close);
  Check(observing && visit(observing.get()) > 0,
        "Sibling must build command results before the shared write");

  const auto backup = root / "regular-navigation-before-save.json";
  std::filesystem::rename(path, backup);
  std::filesystem::create_directory(path);
  apply(AVEN_WORKSPACE_ADD_TAB, work, address, "Failed save", work_profile,
        AVEN_WORKSPACE_INVALID);
  Check(Read(backup) == saved &&
            submit(command.get(), AVEN_COMMAND_NAVIGATE) == address,
        "Failed child save must preserve file and command generation");
  std::filesystem::remove(path);
  std::filesystem::rename(backup, path);
  const auto added = apply(AVEN_WORKSPACE_ADD_TAB, work, address, "New page",
                           work_profile, AVEN_WORKSPACE_OK);
  Check(!added.empty(),
        "Child navigation must return the committed new tab ID");
  submit(command.get(), AVEN_COMMAND_NONE);
  submit(observing.get(), AVEN_COMMAND_NONE);
  apply(AVEN_WORKSPACE_UPDATE_TAB, added, "https://example.org/committed",
        "Committed page", work_profile, AVEN_WORKSPACE_OK);
  apply(AVEN_WORKSPACE_UPDATE_TAB, added, nullptr, "Updated title",
        work_profile, AVEN_WORKSPACE_OK);
  const auto committed_file = Read(path);
  child.reset();
  Check(visit(command.get()) == 0 && visit(edit.get()) == 0 &&
            Read(path) == committed_file,
        "Retained commands must become inert on child teardown without "
        "changing the saved file");
  submit(command.get(), AVEN_COMMAND_NONE);
  Check(visit(observing.get()) > 0, "The sibling command must remain alive");
  primary.reset();
  workspace = Workspace::Open(path, error);
  Check(workspace &&
            Find(*workspace, WorkspaceRowKind::kSpace, home->id)->selected() &&
            Find(*workspace, WorkspaceRowKind::kTab, home_tab)->selected() &&
            Find(*workspace, WorkspaceRowKind::kTab, second)->selected(),
        "The persisted primary and its last selection in the child Space must "
        "survive");
  const auto restored = Find(*workspace, WorkspaceRowKind::kTab, added);
  Check(
      restored && restored->title == "Updated title" &&
          restored->url == "https://example.org/committed" &&
          restored->container_id == work &&
          restored->profile_id == work_profile && !restored->selected(),
      "A child's shared page and both metadata updates must survive relaunch");
}

void CheckRegularWindowTabClose(const std::filesystem::path& root) {
  const auto path = root / "regular-window-close.json";
  std::string error;
  auto workspace = Workspace::Open(path, error);
  Check(workspace.has_value(), "Tab close Workspace did not open");
  const auto home = Find(*workspace, WorkspaceRowKind::kSpace);
  constexpr char pinned_url[] = "https://example.org/saved-pin";
  constexpr char current_url[] = "https://example.org/current-pin";
  const auto ordinary = Change(*workspace, WorkspaceAction::kAddTab, {},
                               "https://example.org/ordinary");
  const auto pane = Change(*workspace, WorkspaceAction::kAddTab, {},
                           "https://example.org/pane");
  Change(*workspace, WorkspaceAction::kAddTabToSplit, pane, ordinary);
  const auto pin =
      Change(*workspace, WorkspaceAction::kAddTab, {}, pinned_url, "Saved pin");
  Change(*workspace, WorkspaceAction::kPinTab, pin);
  Change(*workspace, WorkspaceAction::kUpdateTab, pin, current_url,
         "Current pin");
  workspace.reset();

  const auto encoded = path.u8string();
  std::unique_ptr<void, decltype(&aven_core_workspace_close)> primary(
      aven_core_workspace_open(reinterpret_cast<const char*>(encoded.c_str()),
                               nullptr, nullptr),
      aven_core_workspace_close);
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  using Owned = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  Child child(aven_core_regular_window_open(primary.get(), nullptr),
              aven_core_regular_window_close);
  const Child sibling(aven_core_regular_window_open(primary.get(), nullptr),
                      aven_core_regular_window_close);
  Check(primary && child && sibling,
        "Expected child and sibling sessions for tab close");
  for (auto window : {child.get(), sibling.get()})
    Check(aven_core_regular_window_select(window, AVEN_WORKSPACE_SELECT_TAB,
                                          pin.c_str(),
                                          nullptr) == AVEN_WORKSPACE_OK,
          "Expected the same live tab selected in both children");
  constexpr char page[] = "A3000000-0000-0000-0000-000000000001";
  constexpr char replaced_page[] = "A3000000-0000-0000-0000-000000000002";
  const auto begin = [&](AvenCoreRegularWindowHandle window,
                         const std::string& tab, int32_t expected) {
    int32_t status = -1;
    char* error = nullptr;
    const Owned token(aven_core_regular_window_begin_tab_close(
                          window, tab.c_str(), page, &status, &error),
                      aven_core_dispose_string);
    const Owned message(error, aven_core_dispose_string);
    Check(status == expected &&
              static_cast<bool>(token) == (expected == AVEN_WORKSPACE_OK) &&
              static_cast<bool>(message) == (expected != AVEN_WORKSPACE_OK),
          "Unexpected tab close begin status");
    return token ? std::string(token.get()) : std::string();
  };
  const auto finish = [&](AvenCoreRegularWindowHandle window,
                          const std::string& tab, const std::string& token,
                          const char* generation, bool allowed) {
    return aven_core_regular_window_finish_tab_close(
        window, tab.c_str(), generation, token.c_str(), allowed, nullptr);
  };
  const auto selected = [](AvenCoreRegularWindowHandle window) {
    char* space_id = nullptr;
    char* tab_id = nullptr;
    const auto status =
        aven_core_regular_window_selection(window, &space_id, &tab_id);
    const Owned space(space_id, aven_core_dispose_string);
    const Owned tab(tab_id, aven_core_dispose_string);
    Check(status == AVEN_WORKSPACE_OK && space,
          "Expected a live child selection");
    return tab ? std::string(tab.get()) : std::string();
  };

  const auto initial = Read(path);
  const Owned preview(
      aven_core_workspace_begin_quick_view(
          primary.get(), "https://example.org/preview", pin.c_str(),
          home->profile_id.c_str(), AVEN_LINK_SHIFT_ONLY, replaced_page),
      aven_core_dispose_string);
  Check(preview != nullptr, "Expected primary Quick View on a shared tab");
  begin(child.get(), pin, AVEN_WORKSPACE_BUSY);
  Check(aven_core_workspace_discard_quick_view(primary.get(), preview.get(),
                                               replaced_page) != 0,
        "Can retry after tearing down the source Quick View");
  const auto token = begin(child.get(), pin, AVEN_WORKSPACE_OK);
  begin(sibling.get(), pin, AVEN_WORKSPACE_BUSY);
  int32_t status = -1;
  aven_core_dispose_string(aven_core_workspace_apply(
      primary.get(), AVEN_WORKSPACE_CLOSE_TAB, pin.c_str(), nullptr, nullptr,
      &status, nullptr));
  Check(
      status == AVEN_WORKSPACE_UNSUPPORTED &&
          aven_core_regular_window_close_unloaded_tab(
              sibling.get(), pin.c_str(), 1, nullptr) == AVEN_WORKSPACE_BUSY &&
          finish(sibling.get(), pin, token, page, true) ==
              AVEN_WORKSPACE_INVALID &&
          finish(child.get(), pin, token, replaced_page, true) ==
              AVEN_WORKSPACE_INVALID &&
          finish(child.get(), pin, token, page, false) == AVEN_WORKSPACE_OK &&
          Read(path) == initial,
      "Only the exact owner can resolve the shared lease and veto must never "
      "write");
  const auto pending = begin(child.get(), pin, AVEN_WORKSPACE_OK);
  Check(pending != token && finish(child.get(), pin, token, page, true) ==
                                AVEN_WORKSPACE_INVALID,
        "A prior decision cannot fulfill a retried unload");
  const auto backup = root / "regular-window-close-backup.json";
  std::filesystem::rename(path, backup);
  std::filesystem::create_directory(path);
  Check(finish(child.get(), pin, pending, page, true) != AVEN_WORKSPACE_OK &&
            Read(backup) == initial && selected(child.get()) == pin &&
            selected(sibling.get()) == pin,
        "Failed save must keep the live pin selected in every window");
  std::filesystem::remove(path);
  std::filesystem::rename(backup, path);
  const auto retried = begin(child.get(), pin, AVEN_WORKSPACE_OK);
  Check(finish(child.get(), pin, retried, page, true) == AVEN_WORKSPACE_OK &&
            selected(child.get()).empty() && selected(sibling.get()).empty() &&
            Read(path).find("current-pin") == std::string::npos,
        "An approved save resets and deselects the live pin across windows");

  const auto stale = begin(child.get(), ordinary, AVEN_WORKSPACE_OK);
  begin(sibling.get(), pane, AVEN_WORKSPACE_BUSY);
  const auto update = [&](const char* url) {
    aven_core_dispose_string(aven_core_workspace_apply(
        primary.get(), AVEN_WORKSPACE_UPDATE_TAB, ordinary.c_str(), url,
        nullptr, &status, nullptr));
    Check(status == AVEN_WORKSPACE_OK, "Expected a shared URL update");
  };
  update("https://example.org/moved");
  update("https://example.org/ordinary");
  const auto changed = Read(path);
  Check(finish(child.get(), ordinary, stale, page, true) ==
                AVEN_WORKSPACE_INVALID &&
            Read(path) == changed,
        "An unload cannot authorize retirement after a changed and restored "
        "route");
  begin(child.get(), ordinary, AVEN_WORKSPACE_OK);
  child.reset();
  const auto after_teardown = begin(sibling.get(), ordinary, AVEN_WORKSPACE_OK);
  Check(finish(sibling.get(), ordinary, after_teardown, page, true) ==
                AVEN_WORKSPACE_OK &&
            aven_core_regular_window_close_unloaded_tab(
                sibling.get(), pin.c_str(), 1, nullptr) == AVEN_WORKSPACE_OK,
        "Child teardown releases only its token and unloaded pin removal can "
        "archive");

  primary.reset();
  workspace = Workspace::Open(path, error);
  const auto archived_pin = workspace
                                ? workspace->archive_rows("saved-pin")
                                : std::vector<aven::desktop::ArchiveRow>{};
  Check(workspace && Find(*workspace, WorkspaceRowKind::kTab, pane) &&
            !Find(*workspace, WorkspaceRowKind::kTab, ordinary) &&
            !Find(*workspace, WorkspaceRowKind::kTab, pin) &&
            workspace->archive_rows().size() == 2 && archived_pin.size() == 1 &&
            archived_pin.front().title == "Saved pin",
        "Only ordinary close and explicit unloaded pin removal archive and "
        "persist");
}

void CheckPrimaryUnloadedPinClose(const std::filesystem::path& root) {
  const auto path = root / "primary-unloaded-pin.json";
  std::string error;
  auto workspace = Workspace::Open(path, error);
  Check(workspace.has_value(), "Primary pin Workspace did not open");
  const auto space = Find(*workspace, WorkspaceRowKind::kSpace);
  Check(space.has_value(), "Primary pin Workspace did not have a Space");
  constexpr char saved_url[] = "https://example.org/primary-saved-pin?q=keep";
  const auto pin = Change(*workspace, WorkspaceAction::kAddTab, {}, saved_url,
                          "Primary saved pin");
  const auto folder =
      Change(*workspace, WorkspaceAction::kAddFolder, {}, "Saved pages");
  Change(*workspace, WorkspaceAction::kMoveTabToFolder, pin, folder);
  Change(*workspace, WorkspaceAction::kUpdateTab, pin,
         "https://example.org/primary-away", "Away from pin");
  const auto ordinary = Change(*workspace, WorkspaceAction::kAddTab, {},
                               "https://example.org/primary-ordinary");
  const auto split_pin = Change(*workspace, WorkspaceAction::kAddTab, {},
                                "https://example.org/primary-split-pin");
  Change(*workspace, WorkspaceAction::kPinTab, split_pin);
  Change(*workspace, WorkspaceAction::kAddTabToSplit, split_pin, ordinary);
  workspace.reset();

  const auto encoded = path.u8string();
  std::unique_ptr<void, decltype(&aven_core_workspace_close)> primary(
      aven_core_workspace_open(reinterpret_cast<const char*>(encoded.c_str()),
                               nullptr, nullptr),
      aven_core_workspace_close);
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  Child child(aven_core_regular_window_open(primary.get(), nullptr),
              aven_core_regular_window_close);
  Check(primary && child, "Expected primary and child close handles");
  const auto initial = Read(path);
  const auto close = [&](const char* tab, int32_t expected) {
    char* message = nullptr;
    const auto status =
        aven_core_workspace_close_unloaded_pin(primary.get(), tab, &message);
    const bool received_error = message != nullptr;
    aven_core_dispose_string(message);
    Check(
        status == expected && received_error == (expected != AVEN_WORKSPACE_OK),
        "Unexpected primary unloaded pin close status");
  };
  constexpr char missing[] = "A3000000-0000-0000-0000-000000000003";
  const char ill_formed_utf8[] = {static_cast<char>(0xFF), '\0'};
  Check(aven_core_workspace_close_unloaded_pin(nullptr, pin.c_str(), nullptr) ==
            AVEN_WORKSPACE_INVALID,
        "A missing primary Workspace must be rejected");
  for (const char* invalid :
       {static_cast<const char*>(nullptr), "not-a-uuid", ill_formed_utf8,
        missing, ordinary.c_str(), split_pin.c_str()}) {
    close(invalid, AVEN_WORKSPACE_INVALID);
  }
  constexpr char page[] = "A3000000-0000-0000-0000-000000000004";
  int32_t status = AVEN_WORKSPACE_INVALID;
  const std::unique_ptr<char, decltype(&aven_core_dispose_string)> token(
      aven_core_regular_window_begin_tab_close(child.get(), pin.c_str(), page,
                                               &status, nullptr),
      aven_core_dispose_string);
  Check(token && status == AVEN_WORKSPACE_OK, "Expected a competing tab lease");
  close(pin.c_str(), AVEN_WORKSPACE_BUSY);
  Check(aven_core_regular_window_finish_tab_close(
            child.get(), pin.c_str(), page, token.get(), false, nullptr) ==
                AVEN_WORKSPACE_OK &&
            Read(path) == initial,
        "Rejected closes and a native veto must preserve the Workspace");

  const auto backup = root / "primary-unloaded-pin-before-save.json";
  std::filesystem::rename(path, backup);
  std::filesystem::create_directory(path);
  close(pin.c_str(), AVEN_WORKSPACE_INVALID);
  Check(Read(backup) == initial, "Failed save altered the existing Workspace");
  std::filesystem::remove(path);
  std::filesystem::rename(backup, path);
  close(pin.c_str(), AVEN_WORKSPACE_OK);
  const auto saved = Read(path);
  close(pin.c_str(), AVEN_WORKSPACE_INVALID);
  Check(Read(path) == saved, "Retry archived the same saved pin twice");

  child.reset();
  primary.reset();
  workspace = Workspace::Open(path, error);
  Check(workspace && !Find(*workspace, WorkspaceRowKind::kTab, pin) &&
            Find(*workspace, WorkspaceRowKind::kFolder, folder) &&
            workspace->split_groups().size() == 1,
        "Closing the unloaded pin must retain its folder and unrelated split");
  const auto archive = workspace->archive_rows();
  Check(
      archive.size() == 1 && archive.front().title == "Primary saved pin" &&
          workspace->PrepareArchiveRestore(archive.front().id).url == saved_url,
      "The one archived pin must carry its saved destination and title");
  const auto restored =
      workspace->RestoreArchivedTab(archive.front().id, space->profile_id);
  const auto tab = Find(*workspace, WorkspaceRowKind::kRegular, restored.id);
  Check(restored && tab && tab->id != pin && tab->url == saved_url &&
            tab->title == "Primary saved pin" &&
            !(tab->flags & WorkspaceRow::kPinned) &&
            !Find(*workspace, WorkspaceRowKind::kFolderTab, tab->id) &&
            !Find(*workspace, WorkspaceRowKind::kEssential, tab->id) &&
            workspace->archive_rows().empty(),
        "Reopening must consume the archive and restore an ordinary tab");
}

void CheckPrivateWindow(const std::filesystem::path& root) {
  const auto path = root / "private-source.json";
  constexpr char kPersonal[] = "11000000-0000-0000-0000-000000000001";
  constexpr char kWork[] = "11000000-0000-0000-0000-000000000002";
  constexpr char kWorkSpace[] = "11000000-0000-0000-0000-000000000004";
  constexpr char kOrdinaryTab[] = "11000000-0000-0000-0000-000000000005";
  std::ofstream(path) << R"json({
    "version": 1,
    "profiles": [
      {"id":"11000000-0000-0000-0000-000000000001","name":"Ordinary Personal"},
      {"id":"11000000-0000-0000-0000-000000000002","name":"Ordinary Work",
       "icon":"W","preferences":{"searchEngine":"Brave","suggestions":true,
         "pinnedExtensionIDs":["aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"],
         "searchProviders":[{"id":"11000000-0000-0000-0000-000000000006",
           "name":"Aven docs","queryURL":"https://example.org/docs?q={query}"}]}}
    ],
    "spaces": [
      {"id":"11000000-0000-0000-0000-000000000003","name":"Personal",
       "symbol":"house.fill","profileID":"11000000-0000-0000-0000-000000000001",
       "tabs":[]},
      {"id":"11000000-0000-0000-0000-000000000004","name":"Work",
       "symbol":"briefcase.fill","profileID":"11000000-0000-0000-0000-000000000002",
       "tabs":[{"id":"11000000-0000-0000-0000-000000000005","pinned":false,
         "url":"https://example.org/regular","title":"Ordinary Work Tab",
         "profileID":"11000000-0000-0000-0000-000000000001"}]}
    ],
    "selectedSpaceID":"11000000-0000-0000-0000-000000000003",
    "sidebarPosition":"right",
    "sidebarVisible":false,
    "websiteProfiles":{"work.invalid":"11000000-0000-0000-0000-000000000001"}
  })json";
  using Owner = std::unique_ptr<void, decltype(&aven_core_workspace_close)>;
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  using Private = std::unique_ptr<AvenCorePrivateWindow,
                                  decltype(&aven_core_private_window_close)>;
  using Command = std::unique_ptr<void, decltype(&aven_core_command_close)>;
  using String = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  const auto open = [](const std::filesystem::path& file) {
    const auto raw = file.u8string();
    return Owner(
        aven_core_workspace_open(reinterpret_cast<const char*>(raw.c_str()),
                                 nullptr, nullptr),
        aven_core_workspace_close);
  };
  auto owner = open(path);
  auto outside = open(root / "private-other-owner.json");
  Child other(aven_core_regular_window_open(outside.get(), nullptr),
              aven_core_regular_window_close);
  Child child(aven_core_regular_window_open(owner.get(), nullptr),
              aven_core_regular_window_close);
  Check(owner && outside && other && child, "Regular source must open");
  Check(aven_core_regular_window_select(child.get(),
                                        AVEN_WORKSPACE_SELECT_SPACE, kWorkSpace,
                                        nullptr) == AVEN_WORKSPACE_OK &&
            aven_core_regular_window_select(
                child.get(), AVEN_WORKSPACE_SELECT_TAB, kOrdinaryTab,
                nullptr) == AVEN_WORKSPACE_OK,
        "Child must select the Work Space and its overridden tab");
  const auto saved = Read(path);
  const auto file_count =
      std::distance(std::filesystem::directory_iterator(root),
                    std::filesystem::directory_iterator());
  int32_t status = -1;
  Check(!aven_core_private_window_open(owner.get(), other.get(), &status,
                                       nullptr) &&
            status == AVEN_WORKSPACE_INVALID,
        "A child from a different regular owner is invalid");
  Private window(
      aven_core_private_window_open(owner.get(), child.get(), &status, nullptr),
      aven_core_private_window_close);
  Check(window && status == AVEN_WORKSPACE_OK &&
            !aven_core_private_window_open(owner.get(), nullptr, &status,
                                           nullptr) &&
            status == AVEN_WORKSPACE_BUSY,
        "Only one private session can be open for this owner");
  char* raw_generation = nullptr;
  char* raw_parent = nullptr;
  Check(aven_core_private_window_identity(window.get(), &raw_generation,
                                          &raw_parent) == AVEN_WORKSPACE_OK,
        "Private identity is unavailable");
  const String generation(raw_generation, aven_core_dispose_string);
  const String parent(raw_parent, aven_core_dispose_string);
  Check(parent && std::string_view(parent.get()) == kWork && generation,
        "Native parent derives from the active Space, not the selected tab");

  struct Rows {
    uint32_t sidebar = 0;
    std::string space;
    std::string profile;
    std::string selected;
    std::string title;
    std::string url;
    size_t tabs = 0;
    bool operator==(const Rows&) const = default;
  };
  const auto rows = [](AvenCorePrivateWindowHandle window) {
    Rows rows;
    aven_core_private_window_visit(
        window, &rows,
        [](void* data, int32_t kind, const char* id, const char*,
           const char* profile, const char* title, const char* url, const char*,
           uint32_t flags) {
          auto& rows = *static_cast<Rows*>(data);
          if (kind == AVEN_WORKSPACE_SIDEBAR)
            rows.sidebar = flags;
          if (kind == AVEN_WORKSPACE_SPACE && flags & AVEN_WORKSPACE_SELECTED) {
            Check(std::string_view(title) == "Private Browsing",
                  "Private Space must use its own name");
            rows.space = id;
            rows.profile = profile;
          }
          if (kind == AVEN_WORKSPACE_TAB) {
            ++rows.tabs;
            if (flags & AVEN_WORKSPACE_SELECTED) {
              rows.selected = id;
              rows.title = title;
              rows.url = url;
            }
          }
        });
    return rows;
  };
  const auto initial = rows(window.get());
  Check(!initial.space.empty() && initial.space != kWorkSpace &&
            !initial.profile.empty() && initial.profile != kWork &&
            initial.profile != kPersonal && initial.tabs == 0 &&
            initial.sidebar == (AVEN_WORKSPACE_VISIBLE | AVEN_WORKSPACE_RIGHT),
        "Private browser starts empty and inherits only sidebar side");
  Check(aven_core_private_window_check_navigation(
            window.get(), generation.get(), "https://work.invalid/secret",
            nullptr) == AVEN_NAVIGATION_PROFILE_ALLOWED &&
            aven_core_private_window_check_navigation(
                window.get(), parent.get(), "https://work.invalid/secret",
                nullptr) == AVEN_NAVIGATION_PROFILE_INVALID &&
            aven_core_private_window_check_navigation(
                window.get(), generation.get(), "https://user@work.invalid/",
                nullptr) == AVEN_NAVIGATION_PROFILE_INVALID &&
            aven_core_private_window_check_navigation(
                window.get(), generation.get(), "https://work.invalid/",
                kOrdinaryTab) == AVEN_NAVIGATION_PROFILE_INVALID,
        "Private navigation ignores regular site bindings and validates "
        "generation and page ownership");

  const auto apply = [&](int32_t action, const char* id, const char* value,
                         const char* title = nullptr) {
    return String(
        aven_core_private_window_apply(window.get(), generation.get(), action,
                                       id, value, title, &status, nullptr),
        aven_core_dispose_string);
  };
  const auto tab = apply(AVEN_WORKSPACE_ADD_TAB, initial.space.c_str(),
                         "https://work.invalid/secret");
  Check(tab && status == AVEN_WORKSPACE_OK, "Private tab failed to open");
  apply(AVEN_WORKSPACE_UPDATE_TAB, tab.get(), "https://work.invalid/current",
        "Private tab");
  Check(status == AVEN_WORKSPACE_OK &&
            rows(window.get()).url == "https://work.invalid/current" &&
            rows(window.get()).title == "Private tab" &&
            rows(window.get()).selected == tab.get(),
        "Only private tabs receive page updates");
  apply(AVEN_WORKSPACE_UPDATE_TAB, kOrdinaryTab, nullptr, "Leaked");
  Check(status == AVEN_WORKSPACE_INVALID, "Regular tab is unavailable");
  const auto before_refusals = rows(window.get());
  for (const int32_t action :
       {AVEN_WORKSPACE_ADD_SPACE, AVEN_WORKSPACE_PIN_TAB}) {
    apply(action, nullptr, nullptr);
    Check(status == AVEN_WORKSPACE_UNSUPPORTED &&
              rows(window.get()) == before_refusals && Read(path) == saved,
          "Unsupported private actions must preserve both private and regular "
          "state");
  }
  for (const auto* target :
       std::array<const char*, 4>{nullptr, "not-a-uuid", kOrdinaryTab,
                                  "00000000-0000-0000-0000-000000000000"}) {
    const auto closed = apply(AVEN_WORKSPACE_CLOSE_TAB, target, nullptr);
    Check(
        !closed && status == AVEN_WORKSPACE_INVALID &&
            rows(window.get()) == before_refusals && Read(path) == saved,
        "Private close must reject missing, malformed, regular and absent IDs");
  }
  apply(AVEN_WORKSPACE_SET_SIDEBAR_POSITION, nullptr, "left");
  Check(status == AVEN_WORKSPACE_OK &&
            rows(window.get()).sidebar == AVEN_WORKSPACE_VISIBLE,
        "Private sidebar positioning must be local");

  Command command(aven_core_private_window_command_open(window.get(), 0),
                  aven_core_command_close);
  char* history_profile = nullptr;
  char* history_query = nullptr;
  Check(command &&
            !aven_core_command_begin_history(command.get(), &history_profile,
                                             &history_query) &&
            !history_profile && !history_query,
        "Private command must not request Chromium history");
  auto visible = [](AvenCoreCommandBarHandle command) {
    std::vector<int32_t> results;
    aven_core_command_visit(
        command, &results,
        [](void* context, int32_t kind, const char*, const char*, const char*,
           const char*, int32_t, int32_t) {
          static_cast<std::vector<int32_t>*>(context)->push_back(kind);
        });
    return results;
  };
  const auto submit = [&](int32_t expected) {
    int32_t kind = -1;
    String result(aven_core_command_submit(command.get(), 0, 0, &kind),
                  aven_core_dispose_string);
    Check(result && kind == expected, "Private command submission unavailable");
    return std::string(result.get());
  };
  aven_core_command_set_query(command.get(), "private query");
  Check(
      visible(command.get()) == std::vector<int32_t>{AVEN_COMMAND_NAVIGATION} &&
          submit(AVEN_COMMAND_NAVIGATE)
              .starts_with("https://search.brave.com/search?"),
      "Private search should inherit the active source default");
  aven_core_command_set_query(command.get(), "DOCS");
  Check(visible(command.get()).front() == AVEN_COMMAND_PROVIDER &&
            submit(AVEN_COMMAND_USE_PROVIDER) == "Aven docs",
        "Private command can use local search provider definitions");
  aven_core_command_set_query(command.get(), "swift core");
  visible(command.get());
  Check(submit(AVEN_COMMAND_NAVIGATE) ==
            "https://example.org/docs?q=swift%20core",
        "Only an explicit submission should resolve the provider URL");

  const auto before_close = rows(window.get());
  const auto temporary = apply(AVEN_WORKSPACE_ADD_TAB, initial.space.c_str(),
                               "https://transient.invalid/close", "Temporary");
  Check(temporary && status == AVEN_WORKSPACE_OK &&
            rows(window.get()).tabs == before_close.tabs + 1 &&
            rows(window.get()).selected == temporary.get() &&
            Read(path) == saved,
        "The close fixture must add only an in-memory private tab");
  Check(!apply(AVEN_WORKSPACE_CLOSE_TAB, temporary.get(), nullptr) &&
            status == AVEN_WORKSPACE_OK && rows(window.get()) == before_close &&
            Read(path) == saved,
        "Exact private close must restore the retained tab without a regular "
        "save");
  Check(
      !apply(AVEN_WORKSPACE_CLOSE_TAB, temporary.get(), nullptr) &&
          status == AVEN_WORKSPACE_INVALID &&
          rows(window.get()) == before_close && Read(path) == saved,
      "A retired private tab UUID must refuse without changing either session");
  Check(!visible(command.get()).empty(),
        "The original private command must remain live before teardown");

  window.reset();
  Check(visible(command.get()).empty(), "Closed private command must be inert");
  window.reset(
      aven_core_private_window_open(owner.get(), nullptr, &status, nullptr));
  raw_generation = raw_parent = nullptr;
  Check(window &&
            aven_core_private_window_identity(window.get(), &raw_generation,
                                              &raw_parent) == AVEN_WORKSPACE_OK,
        "Reopen must produce a fresh private session");
  const String next_generation(raw_generation, aven_core_dispose_string);
  const String next_parent(raw_parent, aven_core_dispose_string);
  Check(next_parent && std::string_view(next_parent.get()) == kPersonal &&
            std::string_view(next_generation.get()) != generation.get() &&
            rows(window.get()).tabs == 0 &&
            aven_core_private_window_check_navigation(
                window.get(), generation.get(), "https://work.invalid/",
                nullptr) == AVEN_NAVIGATION_PROFILE_INVALID,
        "Reopen discards old private state and refuses old callbacks");
  owner.reset();
  Check(rows(window.get()).space.empty() &&
            !aven_core_private_window_command_open(window.get(), 0),
        "Releasing the regular owner must leave the retained private handle "
        "inert");
  Check(Read(path) == saved &&
            std::distance(std::filesystem::directory_iterator(root),
                          std::filesystem::directory_iterator()) == file_count,
        "Private interaction must leave regular workspace bytes and files "
        "unchanged");
}

void CheckWebsiteProfileSettings(const std::filesystem::path& root) {
  using Rules = std::vector<std::pair<std::string, std::string>>;
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  using Owner = std::unique_ptr<void, decltype(&aven_core_workspace_close)>;
  using String = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  const auto path = root / "website-profile-settings.json";
  const auto encoded = path.u8string();
  const auto open = [&] {
    return Owner(
        aven_core_workspace_open(reinterpret_cast<const char*>(encoded.c_str()),
                                 nullptr, nullptr),
        aven_core_workspace_close);
  };
  std::string error;
  auto workspace = Workspace::Open(path, error);
  Check(workspace.has_value(), "Website Profiles Workspace did not open");
  const auto home = Find(*workspace, WorkspaceRowKind::kSpace).value();
  const auto work_profile =
      Change(*workspace, WorkspaceAction::kAddProfile, {}, "Work");
  const auto live_id = Change(*workspace, WorkspaceAction::kAddTab, {},
                              "https://example.com/current", "Current page");
  const auto closed_id = Change(*workspace, WorkspaceAction::kAddTab, {},
                                "https://example.com/closed", "Closed page");
  Change(*workspace, WorkspaceAction::kCloseTab, closed_id);
  const auto work_space =
      Change(*workspace, WorkspaceAction::kAddSpace, work_profile, "Work");
  Change(*workspace, WorkspaceAction::kSelectSpace, home.id);
  workspace.reset();

  auto seeded = Read(path);
  const auto final_brace = seeded.find_last_of('}');
  Check(final_brace != std::string::npos, "Workspace must encode an object");
  seeded.insert(final_brace,
                ",\"tabNavigation\":[\"" + live_id +
                    "\",{\"urls\":[\"https://earlier-live.example/current\","
                    "\"https://example.com/current\"],\"selectedIndex\":1},\"" +
                    closed_id +
                    "\",{\"urls\":[\"https://earlier-closed.example/closed\","
                    "\"https://example.com/closed\"],\"selectedIndex\":1}]");
  std::ofstream(path) << seeded;

  auto owner = open();
  Child child(aven_core_regular_window_open(owner.get(), nullptr),
              aven_core_regular_window_close);
  Check(owner && child &&
            aven_core_regular_window_select(
                child.get(), AVEN_WORKSPACE_SELECT_SPACE, work_space.c_str(),
                nullptr) == AVEN_WORKSPACE_OK,
        "Independent child must select Work without changing primary");
  const auto set = [&](const char* input, const char* profile) {
    char* raw_error = nullptr;
    const auto status = aven_core_workspace_set_website_profile(
        owner.get(), input, profile, &raw_error);
    const String error(raw_error, aven_core_dispose_string);
    Check((status == AVEN_WORKSPACE_OK) == !error,
          "Website Profiles must return a status with an owned error");
    return status;
  };
  const auto rows = [&] {
    Rules rules;
    aven_core_workspace_visit_website_profiles(
        owner.get(), &rules,
        [](void* context, const char* host, const char* id) {
          static_cast<Rules*>(context)->emplace_back(host, id);
        });
    return rules;
  };
  const auto can_assign = [&](const char* input, const char* profile) {
    return aven_core_workspace_can_assign_website_profile(owner.get(), input,
                                                          profile) != 0;
  };
  Check(rows().empty(), "No default Website Profiles rules");
  for (const auto* input : {"", "user@example.com", "file:///tmp/example.com",
                            "https://user:pass@example.com/",
                            "chromewebstore.google.com", "\xFF"}) {
    Check(!can_assign(input, work_profile.c_str()) &&
              set(input, work_profile.c_str()) == AVEN_WORKSPACE_INVALID,
          "Invalid and forbidden hosts must be rejected before save");
  }
  Check(!can_assign("example.com", "") && !can_assign("example.com", nullptr) &&
            set("example.com", "") == AVEN_WORKSPACE_INVALID &&
            set("example.com", "00000000-0000-0000-0000-000000000000") ==
                AVEN_WORKSPACE_INVALID,
        "Only null removes and an assignment requires an existing profile");
  const auto* work = work_profile.c_str();
  Check(
      can_assign(" HTTPS://Example.COM.:8443/path ", work) &&
          can_assign("b\xc3\xbc"
                     "cher.example",
                     work) &&
          can_assign("[::1]", work) &&
          set(" HTTPS://Example.COM.:8443/path ", work) == AVEN_WORKSPACE_OK &&
          set("b\xc3\xbc"
              "cher.example",
              work) == AVEN_WORKSPACE_OK &&
          set("[::1]", work) == AVEN_WORKSPACE_OK &&
          rows() == Rules{{"[::1]", work},
                          {"example.com", work},
                          {"xn--bcher-kva.example", work}},
      "Rules must normalize and list canonically sorted hosts and profile IDs");

  struct Reentry {
    AvenCoreWorkspaceHandle owner;
    size_t count = 0;
  } reentry{owner.get()};
  aven_core_workspace_visit_website_profiles(
      owner.get(), &reentry, [](void* context, const char* host, const char*) {
        auto& state = *static_cast<Reentry*>(context);
        ++state.count;
        Check(
            aven_core_workspace_set_website_profile(
                state.owner, host, nullptr, nullptr) == AVEN_WORKSPACE_INVALID,
            "Visitor must reject callback mutation");
        aven_core_workspace_visit_website_profiles(
            state.owner, nullptr, [](void*, const char*, const char*) {
              Check(false, "Nested rule visitor must stay inactive");
            });
      });
  Check(reentry.count == 3 && rows().size() == 3,
        "Reentrant operations must preserve the visited snapshot");
  Check(aven_core_workspace_check_navigation_profile(
            owner.get(), "https://example.com/next", home.profile_id.c_str(),
            live_id.c_str()) == AVEN_NAVIGATION_PROFILE_MISMATCH &&
            aven_core_workspace_check_navigation_profile(
                owner.get(), "https://sub.example.com/next",
                home.profile_id.c_str(),
                live_id.c_str()) == AVEN_NAVIGATION_PROFILE_ALLOWED,
        "Only the exact new host must change later profile decisions");
  Check(set("example.com", home.profile_id.c_str()) == AVEN_WORKSPACE_OK &&
            rows()[1].second == home.profile_id,
        "Settings can reassign a host's rule");
  const auto unchanged = Read(path);
  Check(
      set("EXAMPLE.COM", home.profile_id.c_str()) == AVEN_WORKSPACE_OK &&
          set("absent.example", nullptr) == AVEN_WORKSPACE_OK &&
          Read(path) == unchanged,
      "Idempotent reassignment and absent removal keep saved bytes identical");
  char* child_space = nullptr;
  char* child_tab = nullptr;
  Check(aven_core_regular_window_selection(child.get(), &child_space,
                                           &child_tab) == AVEN_WORKSPACE_OK,
        "Child selection must remain valid");
  const String selected_child(child_space, aven_core_dispose_string);
  const String selected_tab(child_tab, aven_core_dispose_string);
  Check(selected_child && selected_child.get() == work_space && !selected_tab,
        "Rule changes must preserve the child's independent selection");

  const auto before = Read(path);
  const auto saved = rows();
  const auto moved = root / "website-profile-settings-backup.json";
  std::filesystem::rename(path, moved);
  std::filesystem::create_directory(path);
  Check(set("example.com", work) != AVEN_WORKSPACE_OK && rows() == saved &&
            Read(moved) == before,
        "Failed save must leave the rule projection and saved bytes intact");
  Check(set(" Example.COM. ", home.profile_id.c_str()) == AVEN_WORKSPACE_OK &&
            set("absent.example", nullptr) == AVEN_WORKSPACE_OK &&
            rows() == saved,
        "Idempotent reassignment and absent removal must avoid a save");
  std::filesystem::remove(path);
  std::filesystem::rename(moved, path);
  Check(set("https://Example.COM.:80/another", nullptr) == AVEN_WORKSPACE_OK &&
            rows() == Rules{{"[::1]", work}, {"xn--bcher-kva.example", work}},
        "Alternate spelling removes the canonical rule only");
  const auto final_rules = rows();
  child.reset();
  owner.reset();
  owner = open();
  Check(owner && rows() == final_rules, "Rules must survive an actual reopen");
  owner.reset();
  workspace = Workspace::Open(path, error);
  Check(workspace.has_value(), "Saved Workspace did not reopen");
  const auto tab = Find(*workspace, WorkspaceRowKind::kTab, live_id);
  const auto primary = Find(*workspace, WorkspaceRowKind::kSpace, home.id);
  const auto archived = workspace->archive_rows("Closed page");
  Check(
      tab && tab->title == "Current page" && tab->selected() &&
          tab->profile_id == home.profile_id && primary &&
          primary->selected() && archived.size() == 1 &&
          archived.front().title == "Closed page",
      "Settings changes must not migrate tabs, archive, or primary selection");
  const auto durable = Read(path);
  Check(durable.find("earlier-live.example") != std::string::npos &&
            durable.find("earlier-closed.example") != std::string::npos,
        "Saved history for existing and archived tabs must survive rule edits");
}

void CheckBlankGlance(const std::filesystem::path& root) {
  constexpr char kPersonal[] = "41000000-0000-0000-0000-000000000001";
  constexpr char kWork[] = "41000000-0000-0000-0000-000000000002";
  constexpr char kPersonalSpace[] = "41000000-0000-0000-0000-000000000003";
  constexpr char kWorkSpace[] = "41000000-0000-0000-0000-000000000004";
  constexpr char kPrimaryPage[] = "41000000-0000-0000-0000-000000000005";
  constexpr char kChildPage[] = "41000000-0000-0000-0000-000000000006";
  constexpr char kReplacementPage[] = "41000000-0000-0000-0000-000000000007";
  const auto path = root / "Glance-Workspace.json";
  std::ofstream(path) << R"json({
    "version":1,
    "profiles":[
      {"id":"41000000-0000-0000-0000-000000000001","name":"Personal"},
      {"id":"41000000-0000-0000-0000-000000000002","name":"Work",
       "preferences":{"searchEngine":"Brave","suggestions":true}}],
    "spaces":[
      {"id":"41000000-0000-0000-0000-000000000003","name":"Personal","symbol":"house.fill",
       "profileID":"41000000-0000-0000-0000-000000000001","tabs":[]},
      {"id":"41000000-0000-0000-0000-000000000004","name":"Work","symbol":"briefcase.fill",
       "profileID":"41000000-0000-0000-0000-000000000002","tabs":[]}],
    "selectedSpaceID":"41000000-0000-0000-0000-000000000003",
    "websiteProfiles":{"personal.invalid":"41000000-0000-0000-0000-000000000001"}
  })json";

  using Owner = std::unique_ptr<void, decltype(&aven_core_workspace_close)>;
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  using String = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  const auto open = [](const std::filesystem::path& file) {
    const auto raw = file.u8string();
    return Owner(
        aven_core_workspace_open(reinterpret_cast<const char*>(raw.c_str()),
                                 nullptr, nullptr),
        aven_core_workspace_close);
  };
  auto owner = open(path);
  auto foreign = open(root / "Glance-Outside.json");
  Check(owner && foreign, "Glance Workspace owners should open");
  Child child(aven_core_regular_window_open(owner.get(), nullptr),
              aven_core_regular_window_close);
  Child foreign_child(aven_core_regular_window_open(foreign.get(), nullptr),
                      aven_core_regular_window_close);
  Check(child && foreign_child &&
            aven_core_regular_window_select(
                child.get(), AVEN_WORKSPACE_SELECT_SPACE, kWorkSpace,
                nullptr) == AVEN_WORKSPACE_OK,
        "Glance must start from the initiating regular window's Space");
  const auto saved = Read(path);
  const auto begin = [&](const Child* source, const char* profile,
                         const char* page) {
    return String(
        aven_core_workspace_begin_glance(
            owner.get(), source ? source->get() : nullptr, profile, page),
        aven_core_dispose_string);
  };
  Check(!begin(&foreign_child, kPersonal, kPrimaryPage) &&
            !begin(nullptr, kWork, kPrimaryPage) &&
            !begin(&child, kPersonal, kChildPage),
        "Foreign owners and wrong Chromium profiles may not open Glance");
  auto primary = begin(nullptr, kPersonal, kPrimaryPage);
  auto work = begin(&child, kWork, kChildPage);
  Check(primary && work && std::string_view(primary.get()) != work.get() &&
            !begin(nullptr, kPersonal, kReplacementPage) &&
            !begin(&child, kWork, kPrimaryPage),
        "One independent Glance may open per regular window");

  const auto check = [&](const char* url, const char* profile = nullptr,
                         const char* page = nullptr) {
    return aven_core_workspace_check_glance_navigation(
        owner.get(), work.get(), page ? page : kChildPage,
        profile ? profile : kWork, url);
  };
  int32_t kind = -1;
  const auto resolve = [&](const char* input) {
    return String(aven_core_workspace_resolve_glance_input(
                      owner.get(), work.get(), kChildPage, kWork, input, &kind),
                  aven_core_dispose_string);
  };
  auto query = resolve("two words");
  Check(query && kind == AVEN_CORE_SEARCH &&
            std::string_view(query.get())
                .starts_with("https://search.brave.com/"),
        "Glance uses its initiating profile's configured search provider");
  auto address = resolve("https://example.org/typed");
  Check(address && kind == AVEN_CORE_PAGE &&
            std::string_view(address.get()) == "https://example.org/typed" &&
            !resolve("") && kind == AVEN_CORE_INVALID_NAVIGATION &&
            !resolve("https://personal.invalid/typed") &&
            !resolve("https://name:secret@example.org/") && !resolve("\xff"),
        "Typed Glance navigation allows only valid same-profile HTTP(S)");
  Check(check("https://example.org/redirect") ==
                AVEN_NAVIGATION_PROFILE_ALLOWED &&
            check("https://personal.invalid/redirect") ==
                AVEN_NAVIGATION_PROFILE_MISMATCH &&
            check("https://example.org", kPersonal) ==
                AVEN_NAVIGATION_PROFILE_MISMATCH &&
            check("https://example.org", kWork, kPrimaryPage) ==
                AVEN_NAVIGATION_PROFILE_INVALID &&
            check("about:blank") == AVEN_NAVIGATION_PROFILE_INVALID &&
            check("https://name:secret@example.org/") ==
                AVEN_NAVIGATION_PROFILE_INVALID,
        "Every main-frame request must match the actual context and rules");
  Check(aven_core_regular_window_select(
            child.get(), AVEN_WORKSPACE_SELECT_SPACE, kPersonalSpace,
            nullptr) == AVEN_WORKSPACE_OK &&
            check("https://example.org") == AVEN_NAVIGATION_PROFILE_ALLOWED &&
            check("https://example.org", kPersonal) ==
                AVEN_NAVIGATION_PROFILE_MISMATCH,
        "Glance profile stays fixed after the regular window changes Space");

  const auto close = [&] {
    return String(aven_core_workspace_request_glance_close(
                      owner.get(), work.get(), kChildPage),
                  aven_core_dispose_string);
  };
  const auto finish = [&](const char* page, const char* token, int32_t closed) {
    return aven_core_workspace_finish_glance_close(owner.get(), work.get(),
                                                   page, token, closed);
  };
  const auto veto = close();
  Check(veto && !close() && !finish(kPrimaryPage, veto.get(), 1) &&
            check("https://example.org") == AVEN_NAVIGATION_PROFILE_INVALID &&
            !aven_core_workspace_discard_glance(owner.get(), work.get(),
                                                kChildPage) &&
            finish(kChildPage, veto.get(), 0) &&
            check("https://example.org") == AVEN_NAVIGATION_PROFILE_ALLOWED,
        "Pending close stays live, ignores stale replies, and resumes on exact "
        "veto");
  const auto terminal = close();
  child.reset();
  Check(terminal && !finish(kChildPage, veto.get(), 1) &&
            check("https://example.org") == AVEN_NAVIGATION_PROFILE_INVALID &&
            finish(kChildPage, terminal.get(), 1) &&
            !finish(kChildPage, terminal.get(), 1),
        "A detached generation may settle only through its exact terminal "
        "callback");
  Check(
      aven_core_workspace_discard_glance(owner.get(), primary.get(),
                                         kPrimaryPage) &&
          !begin(nullptr, kPersonal, kPrimaryPage) &&
          !begin(nullptr, kPersonal, kChildPage),
      "Failed creation releases the slot without recycling a page generation");
  auto replacement = begin(nullptr, kPersonal, kReplacementPage);
  Check(replacement &&
            !aven_core_workspace_discard_glance(owner.get(), primary.get(),
                                                kReplacementPage) &&
            Read(path) == saved,
        "Blank Glance leaves regular tabs, selections, and persisted bytes "
        "intact");

  std::string error;
  auto native = Workspace::Open(root / "Glance-Native.json", error);
  Check(native.has_value(), "Native Glance Workspace should open");
  const auto profile = Find(*native, WorkspaceRowKind::kProfile);
  Check(profile.has_value(), "Native Glance needs a real profile");
  auto wrapped = native->NewGlance(nullptr, profile->id, kPrimaryPage);
  Check(wrapped && wrapped->generation() == kPrimaryPage &&
            wrapped->profile() == profile->id &&
            wrapped->Resolve("https://example.org/", profile->id) ==
                "https://example.org/" &&
            wrapped->Check("https://example.org/", kWork) ==
                NavigationProfileDecision::kProfileMismatch,
        "Native Glance wrapper passes the actual profile before each load");
  const auto pending = wrapped->RequestClose();
  native.reset();
  Check(!pending.empty() && wrapped->RequestClose().empty() &&
            wrapped->Resolve("example.org", profile->id).empty() &&
            !wrapped->FinishClose(pending, true) && !wrapped->Discard(),
        "The native wrapper cannot access a released Workspace");
}

void CheckProfileReplacement(const std::filesystem::path& root) {
  constexpr char kOldURL[] = "https://source.example/old";
  constexpr char kDestination[] = "https://work.example/destination";
  const auto path = root / "Profile-Replacement.json";
  std::string error;
  auto seed = Workspace::Open(path, error);
  Check(seed.has_value(), "Profile replacement Workspace should open");
  const auto home = Find(*seed, WorkspaceRowKind::kSpace).value();
  const auto work = Change(*seed, WorkspaceAction::kAddProfile, {}, "Work");
  const auto other = Change(*seed, WorkspaceAction::kAddSpace, work, "Work");
  Change(*seed, WorkspaceAction::kSelectSpace, home.id);
  const auto anchor = Change(*seed, WorkspaceAction::kAddTab, {}, kOldURL);
  const auto second = Change(*seed, WorkspaceAction::kAddTab, {},
                             "https://source.example/second");
  Change(*seed, WorkspaceAction::kAddTabToSplit, second, anchor, "stacked");
  const auto split_id = seed->split_groups().at(0).id;
  Change(*seed, WorkspaceAction::kSelectTab, anchor);
  const auto legacy =
      Change(*seed, WorkspaceAction::kAddTab, {}, "https://old.example/intent");
  Change(*seed, WorkspaceAction::kSelectTab, anchor);
  Check(static_cast<bool>(seed->SetWebsiteProfile("work.example", work)),
        "Cross-profile rule must be saved");
  seed.reset();

  auto saved = Read(path);
  const auto legacy_tab = saved.find('"' + legacy + '"');
  const auto legacy_end = saved.find('}', legacy_tab);
  const auto end = saved.find_last_of('}');
  Check(legacy_end != std::string::npos && end != std::string::npos,
        "The seed contains a legacy tab and Workspace object");
  saved.insert(
      end,
      ",\"regularWindowStates\":[{\"id\":\"FFFFFFFF-FFFF-4FFF-AFFF-"
      "FFFFFFFFFFFF\","
      "\"spaceID\":\"" +
          home.id + "\",\"selections\":[\"" + home.id + "\",\"" + anchor +
          "\"]}],"
          "\"tabNavigation\":[\"" +
          anchor + "\",{\"urls\":[\"https://old-history.example/\",\"" +
          kOldURL + "\"],\"selectedIndex\":1}]");
  saved.insert(legacy_end, ",\"pendingWebNavigation\":true");
  std::ofstream(path) << saved;

  using Owner = std::unique_ptr<void, decltype(&aven_core_workspace_close)>;
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  using String = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  const auto open = [](const std::filesystem::path& file) {
    const auto raw = file.u8string();
    return Owner(
        aven_core_workspace_open(reinterpret_cast<const char*>(raw.c_str()),
                                 nullptr, nullptr),
        aven_core_workspace_close);
  };
  auto owner = open(path);
  auto foreign = open(root / "Profile-Replacement-Foreign.json");
  Check(owner && foreign, "Profile replacement seeds should open");
  Child source(aven_core_regular_window_open(owner.get(), nullptr),
               aven_core_regular_window_close);
  Child sibling(aven_core_regular_window_open(owner.get(), nullptr),
                aven_core_regular_window_close);
  Child outsider(aven_core_regular_window_open(foreign.get(), nullptr),
                 aven_core_regular_window_close);
  const auto select = [](const Child& child, int32_t action,
                         const std::string& id) {
    return aven_core_regular_window_select(child.get(), action, id.c_str(),
                                           nullptr) == AVEN_WORKSPACE_OK;
  };
  const auto selected = [](const Child& child) {
    char* space = nullptr;
    char* tab = nullptr;
    const auto status =
        aven_core_regular_window_selection(child.get(), &space, &tab);
    const String space_id(space, aven_core_dispose_string);
    const String tab_id(tab, aven_core_dispose_string);
    return status == AVEN_WORKSPACE_OK && tab_id ? std::string(tab_id.get())
                                                 : std::string();
  };
  Check(source && sibling && outsider &&
            select(source, AVEN_WORKSPACE_SELECT_TAB, anchor) &&
            select(sibling, AVEN_WORKSPACE_SELECT_TAB, anchor),
        "Both child windows can select the old live identity");

  const auto visit_rows = [&] {
    std::vector<WorkspaceRow> rows;
    aven_core_workspace_visit(owner.get(), &rows,
                              aven::desktop::internal::VisitWorkspaceRow);
    return rows;
  };
  const auto row = [&](std::string_view id) {
    const auto rows = visit_rows();
    const auto found =
        std::find_if(rows.begin(), rows.end(), [&](const auto& row) {
          return row.id == id && row.kind == WorkspaceRowKind::kTab;
        });
    return found == rows.end() ? std::optional<WorkspaceRow>()
                               : std::optional(*found);
  };
  const auto update = [&](const std::string& id, const char* url,
                          const char* title) {
    int32_t status = -1;
    const String ignored(
        aven_core_workspace_apply(owner.get(), AVEN_WORKSPACE_UPDATE_TAB,
                                  id.c_str(), url, title, &status, nullptr),
        aven_core_dispose_string);
    return status;
  };
  const auto legacy_row = row(legacy);
  Check(legacy_row &&
            (legacy_row->flags & AVEN_WORKSPACE_PENDING_WEB_NAVIGATION) &&
            update(legacy, "https://old.example/intent", "Legacy title") ==
                AVEN_WORKSPACE_OK &&
            update(legacy, "https://old.example/different", "Wrong") ==
                AVEN_WORKSPACE_UNSUPPORTED &&
            (row(legacy)->flags & AVEN_WORKSPACE_PENDING_WEB_NAVIGATION) &&
            row(legacy)->title == "Legacy title",
        "Legacy pending intent survives same-URL metadata and rejects a "
        "different URL");

  int32_t status = -1;
  const auto prepare = [&](AvenCoreRegularWindowHandle window,
                           const char* profile, const char* expected,
                           const char* url) {
    return String(aven_core_workspace_prepare_profile_replacement(
                      owner.get(), window, anchor.c_str(), home.id.c_str(),
                      profile, expected, url, &status),
                  aven_core_dispose_string);
  };
  const auto commit = [&](const char* new_profile) {
    char* message = nullptr;
    String result(aven_core_workspace_commit_profile_replacement(
                      owner.get(), source.get(), anchor.c_str(),
                      home.id.c_str(), home.profile_id.c_str(), kOldURL,
                      kDestination, new_profile, &status, &message),
                  aven_core_dispose_string);
    const String error(message, aven_core_dispose_string);
    Check((status == AVEN_WORKSPACE_OK) == !error,
          "Commit returns a typed status and owned error");
    return result;
  };
  saved = Read(path);
  auto target =
      prepare(source.get(), home.profile_id.c_str(), kOldURL, kDestination);
  Check(target && target.get() == work && status == AVEN_WORKSPACE_OK &&
            Read(path) == saved &&
            !prepare(outsider.get(), home.profile_id.c_str(), kOldURL,
                     kDestination) &&
            status == AVEN_WORKSPACE_INVALID &&
            !prepare(source.get(), work.c_str(), kOldURL, kDestination) &&
            status == AVEN_WORKSPACE_INVALID &&
            !prepare(source.get(), home.profile_id.c_str(),
                     "https://source.example/stale", kDestination) &&
            status == AVEN_WORKSPACE_INVALID &&
            !prepare(source.get(), home.profile_id.c_str(), kOldURL,
                     "file:///tmp/no") &&
            !prepare(source.get(), home.profile_id.c_str(), kOldURL,
                     "https://u:p@work.example/destination") &&
            !commit(home.profile_id.c_str()) &&
            status == AVEN_WORKSPACE_UNSUPPORTED && Read(path) == saved,
        "Preparation is read-only and validates the source and candidate "
        "context");
  Check(select(source, AVEN_WORKSPACE_SELECT_SPACE, other) &&
            !commit(work.c_str()) && status == AVEN_WORKSPACE_INVALID &&
            select(source, AVEN_WORKSPACE_SELECT_SPACE, home.id),
        "A replaced source Space cannot commit a prepared decision");
  Check(aven_core_workspace_set_website_profile(owner.get(), "work.example",
                                                home.profile_id.c_str(),
                                                nullptr) == AVEN_WORKSPACE_OK,
        "The rule may change while native approval is pending");
  saved = Read(path);
  Check(!commit(work.c_str()) && status == AVEN_WORKSPACE_UNSUPPORTED &&
            Read(path) == saved &&
            aven_core_workspace_set_website_profile(owner.get(), "work.example",
                                                    work.c_str(), nullptr) ==
                AVEN_WORKSPACE_OK,
        "Commit rechecks the latest rule before changing the model");

  const auto backup = root / "Profile-Replacement-Saved.json";
  saved = Read(path);
  std::filesystem::rename(path, backup);
  std::filesystem::create_directory(path);
  Check(!commit(work.c_str()) && status != AVEN_WORKSPACE_OK &&
            row(anchor)->selected() && selected(source) == anchor &&
            selected(sibling) == anchor && Read(backup) == saved,
        "Failed save keeps the exact live and saved source identity");
  std::filesystem::remove(path);
  std::filesystem::rename(backup, path);

  auto replaced = commit(work.c_str());
  Check(replaced && status == AVEN_WORKSPACE_OK && replaced.get() != anchor &&
            !row(anchor),
        "Commit replaces the source with a new durable tab identity");
  const auto replacement = row(replaced.get());
  const std::string replaced_id = replaced.get();
  std::vector<aven::desktop::SplitGroup> groups;
  aven_core_workspace_visit_splits(owner.get(), &groups,
                                   aven::desktop::internal::VisitSplitPane);
  const auto after = Read(path);
  Check(
      replacement && replacement->selected() &&
          replacement->profile_id == work && replacement->url == kDestination &&
          (replacement->flags & AVEN_WORKSPACE_PENDING_WEB_NAVIGATION) &&
          selected(source) == replaced_id && selected(sibling) == replaced_id &&
          groups.size() == 1 && groups[0].id == split_id &&
          groups[0].anchor_id == replaced_id &&
          groups[0].layout == aven::desktop::SplitLayout::kStacked &&
          groups[0].pane_ids == std::vector<std::string>{replaced_id, second} &&
          after.find(anchor) == std::string::npos &&
          after.find("old-history.example") == std::string::npos &&
          after.find("archivedTabs") == std::string::npos &&
          after.find("FFFFFFFF-FFFF-4FFF-AFFF-FFFFFFFFFFFF") !=
              std::string::npos,
      "Replacement updates live and saved selections, split anchor and profile "
      "atomically");

  owner.reset();
  owner = open(path);
  Check(
      owner && row(replaced_id) &&
          update(replaced_id, kDestination, "Replacement title") ==
              AVEN_WORKSPACE_OK &&
          update(replaced_id, "https://work.example/other", nullptr) ==
              AVEN_WORKSPACE_UNSUPPORTED &&
          (row(replaced_id)->flags & AVEN_WORKSPACE_PENDING_WEB_NAVIGATION),
      "Replacement intent survives relaunch without synthetic acknowledgement");

  Child acknowledging(aven_core_regular_window_open(owner.get(), nullptr),
                      aven_core_regular_window_close);
  Check(
      acknowledging &&
          select(acknowledging, AVEN_WORKSPACE_SELECT_SPACE, other),
      "The requesting window can leave the replacement's Space while loading");
  Check(aven_core_workspace_set_website_profile(owner.get(), "redirect.example",
                                                home.profile_id.c_str(),
                                                nullptr) == AVEN_WORKSPACE_OK,
        "Redirect policy can change before acknowledgement");
  constexpr char kRedirect[] = "https://redirect.example/committed";
  const auto acknowledge = [&](AvenCoreRegularWindowHandle window,
                               const char* space, const char* profile,
                               const char* pending, const char* committed,
                               const char* title) {
    char* message = nullptr;
    const auto status = aven_core_workspace_acknowledge_profile_replacement(
        owner.get(), window, replaced_id.c_str(), space, profile, pending,
        committed, title, &message);
    const String error(message, aven_core_dispose_string);
    Check((status == AVEN_WORKSPACE_OK) == !error,
          "Acknowledgement reports a typed result and owned error on failure");
    return status;
  };
  const auto valid_window = acknowledging.get();
  const auto ack = [&](const char* committed) {
    return acknowledge(valid_window, home.id.c_str(), work.c_str(),
                       kDestination, committed, "Committed title");
  };
  saved = Read(path);
  Check(
      ack(kRedirect) == AVEN_WORKSPACE_UNSUPPORTED &&
          ack("https://name:secret@work.example/") ==
              AVEN_WORKSPACE_UNSUPPORTED &&
          ack("file:///tmp/not-a-page") == AVEN_WORKSPACE_UNSUPPORTED &&
          acknowledge(valid_window, home.id.c_str(), home.profile_id.c_str(),
                      kDestination, kDestination,
                      nullptr) == AVEN_WORKSPACE_UNSUPPORTED &&
          acknowledge(valid_window, home.id.c_str(), work.c_str(),
                      "https://work.example/stale", kDestination,
                      nullptr) == AVEN_WORKSPACE_INVALID &&
          acknowledge(valid_window, other.c_str(), work.c_str(), kDestination,
                      kDestination, nullptr) == AVEN_WORKSPACE_INVALID &&
          acknowledge(outsider.get(), home.id.c_str(), work.c_str(),
                      kDestination, kDestination,
                      nullptr) == AVEN_WORKSPACE_INVALID &&
          acknowledge(source.get(), home.id.c_str(), work.c_str(), kDestination,
                      kDestination, nullptr) == AVEN_WORKSPACE_INVALID &&
          row(replaced_id)->url == kDestination && Read(path) == saved,
      "Wrong context, stale intent, or a forbidden redirect cannot "
      "acknowledge");

  Check(aven_core_workspace_set_website_profile(owner.get(), "redirect.example",
                                                work.c_str(),
                                                nullptr) == AVEN_WORKSPACE_OK,
        "The committed redirect is now allowed in the verified profile");
  saved = Read(path);
  std::filesystem::rename(path, backup);
  std::filesystem::create_directory(path);
  Check(ack(kRedirect) != AVEN_WORKSPACE_OK &&
            (row(replaced_id)->flags & AVEN_WORKSPACE_PENDING_WEB_NAVIGATION) &&
            row(replaced_id)->url == kDestination && Read(backup) == saved,
        "Failed acknowledgement save leaves the pending intent reusable");
  std::filesystem::remove(path);
  std::filesystem::rename(backup, path);
  Check(
      ack(kRedirect) == AVEN_WORKSPACE_OK &&
          !(row(replaced_id)->flags & AVEN_WORKSPACE_PENDING_WEB_NAVIGATION) &&
          row(replaced_id)->profile_id == work &&
          row(replaced_id)->url == kRedirect &&
          row(replaced_id)->title == "Committed title",
      "Exact successful acknowledgement saves the redirected address and title "
      "once");
  saved = Read(path);
  Check(ack(kRedirect) == AVEN_WORKSPACE_INVALID && Read(path) == saved,
        "A duplicate acknowledgement has no effect");
  owner.reset();
  owner = open(path);
  Check(owner && row(replaced_id) && row(replaced_id)->url == kRedirect &&
            row(replaced_id)->title == "Committed title" &&
            !(row(replaced_id)->flags & AVEN_WORKSPACE_PENDING_WEB_NAVIGATION),
        "An acknowledged replacement restores its committed address and "
        "cleared intent");
}

}  // namespace

void CheckRegularWindowLayout(const std::filesystem::path& root) {
  using Owner = std::unique_ptr<void, decltype(&aven_core_workspace_close)>;
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  using String = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  using Frame = std::array<double, 4>;
  struct Record {
    std::string id;
    std::optional<Frame> frame;
    int32_t flags;
    bool operator==(const Record&) const = default;
  };
  const auto path = root / "regular-window-layout.json";
  std::string error;
  auto seed = Workspace::Open(path, error);
  Check(seed.has_value(), "Layout seed must open");
  const auto home = Find(*seed, WorkspaceRowKind::kSpace)->id;
  const auto home_tab = Change(*seed, WorkspaceAction::kAddTab, {},
                               "https://home.example/live", "Home draft");
  const auto profile = Change(*seed, WorkspaceAction::kAddProfile, {}, "Work");
  const auto work = Change(*seed, WorkspaceAction::kAddSpace, profile, "Work");
  const auto work_tab = Change(*seed, WorkspaceAction::kAddTab, {},
                               "https://work.example/live", "Work draft");
  Change(*seed, WorkspaceAction::kSelectSpace, home);
  seed.reset();
  const auto open = [](const std::filesystem::path& file) {
    const auto bytes = file.u8string();
    return Owner(
        aven_core_workspace_open(reinterpret_cast<const char*>(bytes.c_str()),
                                 nullptr, nullptr),
        aven_core_workspace_close);
  };
  auto owner = open(path);
  auto foreign = open(root / "foreign-layout.json");
  Check(owner && foreign, "Layout owners must open");
  const auto read = [](void* workspace, int32_t expected = AVEN_WORKSPACE_OK) {
    std::vector<Record> rows;
    const auto status = aven_core_workspace_visit_saved_regular_windows(
        workspace, &rows,
        [](void* context, const char* id, const double* frame, int32_t flags) {
          static_cast<std::vector<Record>*>(context)->push_back(
              {id ? id : "",
               frame ? std::optional(
                           Frame{frame[0], frame[1], frame[2], frame[3]})
                     : std::nullopt,
               flags});
        });
    Check(status == expected, "Unexpected layout visit status");
    return rows;
  };
  const auto select = [](const Child& child, int32_t action,
                         const std::string& target) {
    Check(aven_core_regular_window_select(child.get(), action, target.c_str(),
                                          nullptr) == AVEN_WORKSPACE_OK,
          "Exact child selection failed");
  };
  const auto selection = [](const Child& child) {
    char *space = nullptr, *tab = nullptr;
    Check(aven_core_regular_window_selection(child.get(), &space, &tab) ==
              AVEN_WORKSPACE_OK,
          "Restored selection unavailable");
    String first(space, aven_core_dispose_string);
    String second(tab, aven_core_dispose_string);
    return std::pair(std::string(space ? space : ""),
                     std::string(tab ? tab : ""));
  };
  std::vector<Child> children;
  children.emplace_back(aven_core_regular_window_open(owner.get(), nullptr),
                        aven_core_regular_window_close);
  select(children[0], AVEN_WORKSPACE_SELECT_SPACE, work);
  select(children[0], AVEN_WORKSPACE_SELECT_TAB, work_tab);
  children.emplace_back(
      aven_core_regular_window_open(owner.get(), children[0].get()),
      aven_core_regular_window_close);
  Check(selection(children[1]) == std::pair(work, std::string()),
        "A new descendant must use its initiating child's Space without a tab");
  select(children[1], AVEN_WORKSPACE_SELECT_SPACE, home);
  select(children[1], AVEN_WORKSPACE_SELECT_TAB, home_tab);
  children.emplace_back(aven_core_regular_window_open(owner.get(), nullptr),
                        aven_core_regular_window_close);
  Check(children[2] &&
            Read(path).find("\"regularWindowStates\"") == std::string::npos,
        "Legacy runtime windows alone must not pretend to persist a layout");
  std::vector<AvenCoreRegularWindowHandle> handles;
  for (const auto& child : children)
    handles.push_back(child.get());
  std::vector<int32_t> present{1, 1, 0};
  std::vector<double> frames{-100.5, 40,  900, 720, 60, 80,
                             1000,   800, 0,   0,   0,  0};
  const Frame primary{20, 30, 1100, 850};
  const auto save = [&](const auto& ids, const auto& has_frame,
                        const auto& geometry, const double* main_frame,
                        int32_t hidden, int32_t expected) {
    char* message = nullptr;
    const auto status = aven_core_workspace_save_regular_window_layout(
        owner.get(), ids.data(), has_frame.data(), geometry.data(),
        static_cast<int32_t>(ids.size()), main_frame, hidden, &message);
    String text(message, aven_core_dispose_string);
    Check(status == expected && bool(text) == (expected != AVEN_WORKSPACE_OK),
          "Layout save status/error ownership mismatch");
  };
  save(handles, present, frames, primary.data(), 1, AVEN_WORKSPACE_OK);
  const auto committed = read(owner.get());
  Check(committed.size() == 4 && committed[0].id.empty() &&
            committed[0].flags ==
                (AVEN_REGULAR_LAYOUT_PRIMARY | AVEN_REGULAR_LAYOUT_HIDDEN) &&
            committed[0].frame == primary &&
            committed[1].frame == Frame{-100.5, 40, 900, 720} &&
            !committed[3].frame,
        "Layout must project primary metadata and ordered child frames");
  const auto bytes = Read(path);
  struct Reentry {
    void* owner;
    size_t callbacks = 0;
  } reentry{owner.get()};
  Check(aven_core_workspace_visit_saved_regular_windows(
            owner.get(), &reentry,
            [](void* context, const char*, const double*, int32_t) {
              auto& probe = *static_cast<Reentry*>(context);
              ++probe.callbacks;
              Check(
                  !aven_core_regular_window_open(probe.owner, nullptr),
                  "Layout visitor must not admit a reentrant factory mutation");
            }) == AVEN_WORKSPACE_OK &&
            reentry.callbacks == committed.size() && Read(path) == bytes,
        "Layout callbacks must visit one frozen snapshot without mutation");
  const auto refuse = [&](auto operation) {
    operation();
    Check(Read(path) == bytes && read(owner.get()) == committed,
          "A refused layout changed memory or saved bytes");
  };
  refuse([&] {
    auto duplicate = handles;
    duplicate[1] = duplicate[0];
    save(duplicate, present, frames, primary.data(), 1, AVEN_WORKSPACE_INVALID);
  });
  Child outsider(aven_core_regular_window_open(foreign.get(), nullptr),
                 aven_core_regular_window_close);
  const auto route = [&](const std::string& tab, const auto& ids,
                         const std::vector<int32_t>& visibility, int32_t focus,
                         int32_t expected, int32_t status = AVEN_WORKSPACE_OK) {
    int32_t host = 99;
    Check(aven_core_workspace_regular_window_page_host(
              owner.get(), tab.c_str(), ids.data(),
              static_cast<int32_t>(ids.size()), visibility.data(), focus,
              &host) == status &&
              host == expected,
          "Shared page-host policy/owner authentication mismatch");
  };
  route(home_tab, handles, {1, 1, 1, 1}, 2, 2);
  route(home_tab, handles, {1, 1, 1, 1}, 0, 0);
  route(home_tab, handles, {1, 1, 1, 1}, 1, 0);
  route(home_tab, handles, {0, 1, 1, 1}, 1, 2);
  route(home_tab, handles, {0, 0, 0, 0}, 2, -1);
  route(home_tab, handles, {1, 1, 1, 1}, 4, -1, AVEN_WORKSPACE_INVALID);
  route(home_tab, handles, {1, 1, 2, 1}, 2, -1, AVEN_WORKSPACE_INVALID);
  Check(selection(children[0]) == std::pair(work, work_tab) &&
            selection(children[1]) == std::pair(home, home_tab) &&
            Read(path) == bytes,
        "Page-host queries must not force deselection or write shared state");
  auto ordered = handles;
  std::swap(ordered[0], ordered[1]);
  route(home_tab, ordered, {0, 1, 1, 1}, -1, 1);
  auto duplicate_route = handles;
  duplicate_route[0] = duplicate_route[1];
  route(home_tab, duplicate_route, {1, 1, 1, 1}, 0, -1, AVEN_WORKSPACE_INVALID);
  auto foreign_route = handles;
  foreign_route[0] = outsider.get();
  route(home_tab, foreign_route, {1, 1, 1, 1}, 0, -1, AVEN_WORKSPACE_INVALID);
  foreign_route[0] = reinterpret_cast<AvenCoreRegularWindowHandle>(owner.get());
  route(home_tab, foreign_route, {1, 1, 1, 1}, 0, -1, AVEN_WORKSPACE_INVALID);
  Child retired(aven_core_regular_window_open(owner.get(), nullptr),
                aven_core_regular_window_close);
  auto stale = retired.get();
  retired.reset();
  auto stale_route = handles;
  stale_route[0] = stale;
  route(home_tab, stale_route, {1, 1, 1, 1}, 0, -1, AVEN_WORKSPACE_INVALID);
  int32_t refused_host = 99;
  Check(aven_core_workspace_regular_window_page_host(
            owner.get(), home_tab.c_str(), nullptr,
            std::numeric_limits<int32_t>::max(), nullptr, 0,
            &refused_host) == AVEN_WORKSPACE_INVALID &&
            refused_host == -1,
        "Routing count mismatch must refuse before array access");
  refuse([&] {
    auto wrong = handles;
    wrong[0] = outsider.get();
    save(wrong, present, frames, primary.data(), 1, AVEN_WORKSPACE_INVALID);
    wrong[0] = reinterpret_cast<AvenCoreRegularWindowHandle>(owner.get());
    save(wrong, present, frames, primary.data(), 1, AVEN_WORKSPACE_INVALID);
  });
  refuse([&] {
    auto bad_flag = present;
    bad_flag[0] = 2;
    save(handles, bad_flag, frames, primary.data(), 1, AVEN_WORKSPACE_INVALID);
    save(handles, present, frames, primary.data(), 2, AVEN_WORKSPACE_INVALID);
  });
  for (const auto invalid : {std::numeric_limits<double>::infinity(),
                             std::numeric_limits<double>::quiet_NaN()}) {
    refuse([&] {
      auto bad = frames;
      bad[0] = invalid;
      save(handles, present, bad, primary.data(), 1, AVEN_WORKSPACE_INVALID);
    });
  }
  refuse([&] {
    auto bad = frames;
    bad[2] = 0;
    save(handles, present, bad, primary.data(), 1, AVEN_WORKSPACE_INVALID);
    Check(aven_core_workspace_save_regular_window_layout(
              owner.get(), nullptr, nullptr, nullptr,
              std::numeric_limits<int32_t>::max(), nullptr, 0,
              nullptr) == AVEN_WORKSPACE_INVALID &&
              aven_core_workspace_save_regular_window_layout(
                  owner.get(), nullptr, nullptr, nullptr, -1, nullptr, 0,
                  nullptr) == AVEN_WORKSPACE_INVALID,
          "Mismatched/negative count must refuse before reading arrays");
    Check(aven_core_workspace_save_regular_window_layout(
              owner.get(), nullptr, nullptr, nullptr, 3, nullptr, 0, nullptr) ==
                  AVEN_WORKSPACE_INVALID &&
              aven_core_workspace_save_regular_window_layout(
                  owner.get(), handles.data(), nullptr, frames.data(), 3,
                  nullptr, 0, nullptr) == AVEN_WORKSPACE_INVALID,
          "A matching nonzero count still requires the complete input arrays");
    const Frame invalid_primary{0, 0, 0, 700};
    save(handles, present, frames, invalid_primary.data(), 0,
         AVEN_WORKSPACE_INVALID);
  });
  const auto moved = root / "layout-before-save-failure.json";
  std::filesystem::rename(path, moved);
  std::filesystem::create_directory(path);
  const Frame changed{40, 50, 1200, 900};
  save(handles, present, frames, changed.data(), 1, AVEN_WORKSPACE_INVALID);
  Check(read(owner.get()) == committed && Read(moved) == bytes,
        "Failed atomic layout save must retain live and durable state");
  std::filesystem::remove(path);
  std::filesystem::rename(moved, path);

  children.clear();
  owner.reset();
  owner = open(path);
  Check(read(owner.get()) == committed, "Saved layout must reopen unchanged");
  for (size_t i = 1; i < committed.size(); ++i) {
    int32_t status = -1;
    children.emplace_back(
        aven_core_regular_window_restore(owner.get(), committed[i].id.c_str(),
                                         &status, nullptr),
        aven_core_regular_window_close);
    Check(children.back() && status == AVEN_WORKSPACE_OK,
          "Each saved child must restore with its exact durable ID");
  }
  Check(selection(children[0]) == std::pair(work, work_tab) &&
            selection(children[1]) == std::pair(home, home_tab),
        "Restoration must retain independent per-window selections/profiles");
  Check(!aven_core_regular_window_restore(owner.get(), committed[1].id.c_str(),
                                          nullptr, nullptr) &&
            Read(path) == bytes,
        "Restoring an already-live saved ID must refuse without a write");
  children[0].reset();
  children[0] =
      Child(aven_core_regular_window_restore(
                owner.get(), committed[1].id.c_str(), nullptr, nullptr),
            aven_core_regular_window_close);
  Check(children[0] && selection(children[0]) == std::pair(work, work_tab),
        "A retired runtime may reopen the same stable saved record");
  while (children.size() < 33)
    children.emplace_back(aven_core_regular_window_open(owner.get(), nullptr),
                          aven_core_regular_window_close);
  handles.clear();
  for (const auto& child : children) {
    Check(bool(child), "Core must not introduce a fixture-sized runtime cap");
    handles.push_back(child.get());
  }
  present.assign(33, 0);
  frames.assign(4 * 33, 0);
  save(handles, present, frames, primary.data(), 1, AVEN_WORKSPACE_OK);
  const auto all = Read(path);
  size_t records = 0, offset = 0;
  while ((offset = all.find("\"spaceID\"", offset)) != std::string::npos) {
    ++records;
    offset += 9;
  }
  Check(records == 33 && read(owner.get()).size() == 33,
        "Save must retain all33 records while restore visit uses first32");
  children.clear();
  Check(aven_core_workspace_save_regular_window_layout(
            owner.get(), nullptr, nullptr, nullptr, 0, nullptr, 1, nullptr) ==
                AVEN_WORKSPACE_INVALID &&
            aven_core_workspace_save_regular_window_layout(
                owner.get(), nullptr, nullptr, nullptr, 0, nullptr, 0,
                nullptr) == AVEN_WORKSPACE_OK,
        "Empty layout permits null arrays and cannot hide its sole primary");
  Check(read(owner.get()).size() == 1 &&
            read(owner.get())[0].flags == AVEN_REGULAR_LAYOUT_PRIMARY,
        "Removing final child must retain a visible primary metadata row");
  owner.reset();
  auto disabled = all;
  Check(disabled.find("\"preferences\"") == std::string::npos,
        "Fixture expects absent browser preferences before disabled restore");
  disabled.insert(disabled.size() - 1,
                  ",\"preferences\":{\"restoreSession\":false}");
  std::ofstream(path) << disabled;
  owner = open(path);
  Check(owner && read(owner.get(), AVEN_WORKSPACE_UNSUPPORTED).empty() &&
            !aven_core_regular_window_restore(
                owner.get(), committed[1].id.c_str(), nullptr, nullptr) &&
            aven_core_workspace_save_regular_window_layout(
                owner.get(), nullptr, nullptr, nullptr, 0, nullptr, 0,
                nullptr) == AVEN_WORKSPACE_UNSUPPORTED &&
            Read(path) == disabled,
        "Disabled restoration must neither expose nor replace saved layout");
  const auto split_path = root / "split-page-host.json";
  auto split_seed = Workspace::Open(split_path, error);
  Check(split_seed.has_value(), "Split page-host seed must open");
  const auto left = Change(*split_seed, WorkspaceAction::kAddTab, {},
                           "https://split.example/left", "Left");
  const auto right = Change(*split_seed, WorkspaceAction::kAddTab, {},
                            "https://split.example/right", "Right");
  Change(*split_seed, WorkspaceAction::kAddTabToSplit, right, left);
  Check(Find(*split_seed, WorkspaceRowKind::kTab, right)->selected(),
        "Split policy fixture must select the second pane");
  split_seed.reset();
  auto split_owner = open(split_path);
  const int32_t available = 1;
  int32_t split_host = 99;
  Check(aven_core_workspace_regular_window_page_host(
            split_owner.get(), left.c_str(), nullptr, 0, &available, 0,
            &split_host) == AVEN_WORKSPACE_OK &&
            split_host == 0,
        "An unselected visible Split pane must remain logically eligible");
}
void CheckRegularWindowSelectionPersistence(const std::filesystem::path& root,
                                            bool tab_first) {
  using Owner = std::unique_ptr<void, decltype(&aven_core_workspace_close)>;
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  using String = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  using Frame = std::array<double, 4>;
  struct Record {
    std::string id;
    std::optional<Frame> frame;
    int32_t flags;
    bool operator==(const Record&) const = default;
  };
  const auto path = root / "selection-persistence.json";
  std::string error;
  auto seed = Workspace::Open(path, error);
  Check(seed.has_value(), "Selection persistence seed must open");
  const auto home = Find(*seed, WorkspaceRowKind::kSpace)->id;
  const auto home_profile = Find(*seed, WorkspaceRowKind::kProfile)->id;
  const auto first =
      Change(*seed, WorkspaceAction::kAddTab, {}, "https://home.example/first");
  const auto second = Change(*seed, WorkspaceAction::kAddTab, {},
                             "https://home.example/second");
  const auto profile = Change(*seed, WorkspaceAction::kAddProfile, {}, "Work");
  const auto work = Change(*seed, WorkspaceAction::kAddSpace, profile, "Work");
  const auto work_first =
      Change(*seed, WorkspaceAction::kAddTab, {}, "https://work.example/first");
  const auto work_second = Change(*seed, WorkspaceAction::kAddTab, {},
                                  "https://work.example/second");
  Change(*seed, WorkspaceAction::kSelectTab, first);
  seed.reset();
  const auto open = [](const auto& file) {
    const auto bytes = file.u8string();
    return Owner(
        aven_core_workspace_open(reinterpret_cast<const char*>(bytes.c_str()),
                                 nullptr, nullptr),
        aven_core_workspace_close);
  };
  const auto read = [](void* owner) {
    std::vector<Record> records;
    Check(aven_core_workspace_visit_saved_regular_windows(
              owner, &records,
              [](void* context, const char* id, const double* frame,
                 int32_t flags) {
                static_cast<std::vector<Record>*>(context)->push_back(
                    {id ? id : "",
                     frame ? std::optional(
                                 Frame{frame[0], frame[1], frame[2], frame[3]})
                           : std::nullopt,
                     flags});
              }) == AVEN_WORKSPACE_OK,
          "Selection persistence layout read failed");
    return records;
  };
  const auto selection = [](const Child& child) {
    char *space = nullptr, *tab = nullptr;
    Check(aven_core_regular_window_selection(child.get(), &space, &tab) ==
              AVEN_WORKSPACE_OK,
          "Selection persistence child read failed");
    String selected_space(space, aven_core_dispose_string);
    String selected_tab(tab, aven_core_dispose_string);
    return std::pair(std::string(space ? space : ""),
                     std::string(tab ? tab : ""));
  };
  const auto select = [](const Child& child, int32_t action,
                         const std::string& id, bool success = true) {
    char* message = nullptr;
    const auto status = aven_core_regular_window_select(child.get(), action,
                                                        id.c_str(), &message);
    String text(message, aven_core_dispose_string);
    Check((status == AVEN_WORKSPACE_OK) == success && bool(text) != success,
          "Selection persistence status/error ownership mismatch");
  };
  auto owner = open(path);
  Check(bool(owner), "Selection persistence owner must open");
  std::vector<Child> children;
  for (int i = 0; i < 3; ++i)
    children.emplace_back(aven_core_regular_window_open(owner.get(), nullptr),
                          aven_core_regular_window_close);
  select(children[1], AVEN_WORKSPACE_SELECT_SPACE, work);
  select(children[1], AVEN_WORKSPACE_SELECT_TAB, work_second);
  select(children[2], AVEN_WORKSPACE_SELECT_TAB, first);
  const std::array handles{children[2].get(), children[0].get(),
                           children[1].get()};
  const std::array<int32_t, 3> present{1, 0, 1};
  const std::array<double, 12> frames{-30, 40, 900, 700, 0,    0,
                                      0,   0,  70,  80,  1000, 800};
  const Frame primary{20, 30, 1100, 850};
  Check(aven_core_workspace_save_regular_window_layout(
            owner.get(), handles.data(), present.data(), frames.data(), 3,
            primary.data(), 0, nullptr) == AVEN_WORKSPACE_OK,
        "Initial blank-child complete layout save failed");
  const auto layout = read(owner.get());
  Check(layout.size() == 4 && layout[0].frame == primary &&
            layout[1].frame == Frame{-30, 40, 900, 700} && !layout[2].frame &&
            layout[3].frame == Frame{70, 80, 1000, 800},
        "Initial ordered layout/frame fixture mismatch");
  const auto disk_selection = [&](size_t index) {
    const auto readback = root / "saved-byte-readback.json";
    std::filesystem::copy_file(
        path, readback, std::filesystem::copy_options::overwrite_existing);
    auto reopened = open(readback);
    Check(bool(reopened), "Actual saved bytes must reopen independently");
    Child restored(
        aven_core_regular_window_restore(
            reopened.get(), layout[index].id.c_str(), nullptr, nullptr),
        aven_core_regular_window_close);
    Check(bool(restored), "Independent saved child must restore");
    return selection(restored);
  };
  // Original live handles stay open: no geometry or owner-close save can help.
  if (tab_first) {
    select(children[0], AVEN_WORKSPACE_SELECT_TAB, second);
    Check(disk_selection(2) == std::pair(home, second),
          "Child tab selection was not durable without a later layout save");
    return;
  }
  select(children[0], AVEN_WORKSPACE_SELECT_SPACE, work);
  Check(disk_selection(2) == std::pair(work, std::string()),
        "Child Space selection was not durable without a later layout save");
  select(children[0], AVEN_WORKSPACE_SELECT_TAB, work_first);
  Check(disk_selection(2) == std::pair(work, work_first) &&
            disk_selection(1) == std::pair(home, first) &&
            disk_selection(3) == std::pair(work, work_second) &&
            read(owner.get()) == layout,
        "Child selection save changed sibling selection, order or frames");
  const auto committed = Read(path);
  const auto before = selection(children[0]);
  const auto moved = root / "before-selection-refusal.json";
  std::filesystem::rename(path, moved);
  std::filesystem::create_directory(path);
  select(children[0], AVEN_WORKSPACE_SELECT_SPACE, home, false);
  Check(selection(children[0]) == before &&
            selection(children[1]) == std::pair(work, work_second) &&
            Read(moved) == committed,
        "Refused selection save changed live future selection or file bytes");
  std::filesystem::remove(path);
  std::filesystem::rename(moved, path);
  select(children[0], AVEN_WORKSPACE_SELECT_SPACE, home);
  select(children[0], AVEN_WORKSPACE_SELECT_TAB, second);
  Check(disk_selection(2) == std::pair(home, second),
        "Selection save retry did not persist the exact new selection");
  const auto before_release = Read(path);
  children.clear();
  owner.reset();
  Check(Read(path) == before_release,
        "Core handle retirement must not supply another layout save");
  owner = open(path);
  Child active(aven_core_regular_window_restore(
                   owner.get(), layout[2].id.c_str(), nullptr, nullptr),
               aven_core_regular_window_close);
  int32_t status = -1;
  String changed(
      aven_core_workspace_apply(owner.get(), AVEN_WORKSPACE_SET_SIDEBAR_VISIBLE,
                                "", "false", "", &status, nullptr),
      aven_core_dispose_string);
  Check(status == AVEN_WORKSPACE_OK && read(owner.get()) == layout &&
            disk_selection(1) == std::pair(home, first) &&
            disk_selection(3) == std::pair(work, work_second) &&
            disk_selection(2) == std::pair(home, second),
        "Partial-restore primary save dropped unopened records or metadata");
  const auto primary_readback = root / "primary-byte-readback.json";
  std::filesystem::copy_file(path, primary_readback);
  auto primary_read = Workspace::Open(primary_readback, error);
  Check(primary_read &&
            Find(*primary_read, WorkspaceRowKind::kSpace, home)->selected() &&
            Find(*primary_read, WorkspaceRowKind::kTab, first)->selected(),
        "Child metadata save borrowed the primary selection");
  primary_read.reset();
  Child sibling(aven_core_regular_window_restore(
                    owner.get(), layout[3].id.c_str(), nullptr, nullptr),
                aven_core_regular_window_close);
  select(sibling, AVEN_WORKSPACE_SELECT_TAB, second);
  Check(aven_core_regular_window_close_unloaded_tab(
            active.get(), second.c_str(), 0, nullptr) == AVEN_WORKSPACE_OK &&
            selection(active) == std::pair(home, first) &&
            selection(sibling) == std::pair(home, std::string()) &&
            disk_selection(2) == selection(active) &&
            disk_selection(3) == selection(sibling) &&
            disk_selection(1) == std::pair(home, first) &&
            read(owner.get()) == layout,
        "Shared close saved stale or borrowed outside-window selections");
  select(active, AVEN_WORKSPACE_SELECT_TAB, work_first);
  select(sibling, AVEN_WORKSPACE_SELECT_TAB, work_first);
  Check(aven_core_workspace_set_website_profile(owner.get(), "home.example",
                                                home_profile.c_str(),
                                                nullptr) == AVEN_WORKSPACE_OK,
        "Replacement fixture must use the actual saved profile policy");
  String verified(
      aven_core_workspace_prepare_profile_replacement(
          owner.get(), active.get(), work_first.c_str(), work.c_str(),
          profile.c_str(), "https://work.example/first",
          "https://home.example/replaced", &status),
      aven_core_dispose_string);
  Check(
      verified && verified.get() == home_profile && status == AVEN_WORKSPACE_OK,
      "Actual replacement preparation must resolve the bound profile");
  String adopted(
      aven_core_workspace_commit_profile_replacement(
          owner.get(), active.get(), work_first.c_str(), work.c_str(),
          profile.c_str(), "https://work.example/first",
          "https://home.example/replaced", verified.get(), &status, nullptr),
      aven_core_dispose_string);
  Check(adopted && status == AVEN_WORKSPACE_OK &&
            selection(active) == std::pair(work, std::string(adopted.get())) &&
            selection(sibling) == selection(active) &&
            disk_selection(2) == selection(active) &&
            disk_selection(3) == selection(sibling) &&
            disk_selection(1) == std::pair(home, first) &&
            read(owner.get()) == layout &&
            Read(path).find(work_first) == std::string::npos,
        "Replacement saved stale outside-window identities or changed layout");
  Child unrecorded(aven_core_regular_window_open(owner.get(), nullptr),
                   aven_core_regular_window_close);
  select(unrecorded, AVEN_WORKSPACE_SELECT_TAB, work_second);
  Check(read(owner.get()) == layout,
        "Selection refresh invented membership for an unrecorded child");
  const std::array complete{active.get(), sibling.get(), unrecorded.get()};
  const std::array<int32_t, 3> no_frames{0, 0, 0};
  const std::array<double, 12> ignored{};
  Check(aven_core_workspace_save_regular_window_layout(
            owner.get(), complete.data(), no_frames.data(), ignored.data(), 3,
            nullptr, 0, nullptr) == AVEN_WORKSPACE_OK,
        "Explicit complete layout could not replace the saved owner set");
  const auto replaced = read(owner.get());
  Check(
      replaced.size() == 4 && replaced[1].id == layout[2].id &&
          replaced[2].id == layout[3].id &&
          std::none_of(replaced.begin(), replaced.end(),
                       [&](const auto& row) { return row.id == layout[1].id; }),
      "Only complete-layout save may add/remove saved owner records");
}

void CheckRegularWindowSidebar(const std::filesystem::path& root) {
  using Owner = std::unique_ptr<void, decltype(&aven_core_workspace_close)>;
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  using String = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  struct Scene {
    std::string space, folder, profile;
    std::array<std::string, 3> ordinary;
    std::array<std::string, 4> pins;
  };
  const auto path = root / "regular-sidebar.json";
  std::string error;
  auto seed = Workspace::Open(path, error);
  Check(bool(seed), "Sidebar seed must open");
  const auto make_scene = [&](const std::string& space) {
    Change(*seed, WorkspaceAction::kSelectSpace, space);
    Scene scene;
    scene.space = space;
    scene.profile = Find(*seed, WorkspaceRowKind::kSpace, space)->profile_id;
    scene.folder = Change(*seed, WorkspaceAction::kAddFolder, {}, "Folder");
    for (size_t i = 0; i < scene.ordinary.size(); ++i)
      scene.ordinary[i] =
          Change(*seed, WorkspaceAction::kAddTab, {},
                 "https://sidebar.example/" + std::to_string(i), "Draft");
    for (size_t i = 0; i < scene.pins.size(); ++i) {
      scene.pins[i] = Change(*seed, WorkspaceAction::kAddTab, {},
                             "https://pin.example/" + std::to_string(i), "Pin");
      Change(*seed, WorkspaceAction::kPinTab, scene.pins[i]);
      if (i != 1)
        Change(*seed, WorkspaceAction::kUpdateTab, scene.pins[i],
               "https://away.example/" + std::to_string(i), "Away");
    }
    Change(*seed, WorkspaceAction::kMakeEssential, scene.pins[2]);
    const auto member = Change(*seed, WorkspaceAction::kAddTab, {},
                               "https://split.example/", "Split");
    Change(*seed, WorkspaceAction::kAddTabToSplit, scene.pins[3], member);
    Change(*seed, WorkspaceAction::kSelectTab, scene.ordinary[0]);
    return scene;
  };
  const auto home = make_scene(Find(*seed, WorkspaceRowKind::kSpace)->id);
  const auto work =
      make_scene(Change(*seed, WorkspaceAction::kAddSpace, {}, "Work"));
  const auto study =
      make_scene(Change(*seed, WorkspaceAction::kAddSpace, {}, "Study"));
  Change(*seed, WorkspaceAction::kSelectSpace, home.space);
  seed.reset();
  const auto open = [](const std::filesystem::path& file) {
    const auto value = file.u8string();
    return Owner(
        aven_core_workspace_open(reinterpret_cast<const char*>(value.c_str()),
                                 nullptr, nullptr),
        aven_core_workspace_close);
  };
  auto owner = open(path);
  auto foreign = open(root / "foreign-sidebar.json");
  Child a(aven_core_regular_window_open(owner.get(), nullptr),
          aven_core_regular_window_close);
  Child b(aven_core_regular_window_open(owner.get(), nullptr),
          aven_core_regular_window_close);
  Child other(aven_core_regular_window_open(foreign.get(), nullptr),
              aven_core_regular_window_close);
  const auto select = [](const Child& child, const Scene& scene) {
    Check(aven_core_regular_window_select(
              child.get(), AVEN_WORKSPACE_SELECT_SPACE, scene.space.c_str(),
              nullptr) == AVEN_WORKSPACE_OK &&
              aven_core_regular_window_select(
                  child.get(), AVEN_WORKSPACE_SELECT_TAB,
                  scene.ordinary[0].c_str(), nullptr) == AVEN_WORKSPACE_OK,
          "Child must select its distinct source Space/tab");
  };
  select(a, work);
  select(b, study);
  struct Row {
    int32_t kind;
    std::string id, container;
    uint32_t flags;
    bool operator==(const Row&) const = default;
  };
  const auto rows = [&](AvenCoreRegularWindowHandle child) {
    std::vector<Row> result;
    const auto visitor = +[](void* context, int32_t kind, const char* id,
                             const char* container, const char*, const char*,
                             const char*, const char*, uint32_t flags) {
      static_cast<std::vector<Row>*>(context)->push_back(
          {kind, id, container, flags});
    };
    if (child)
      aven_core_regular_window_visit(child, &result, visitor);
    else
      aven_core_workspace_visit(owner.get(), &result, visitor);
    return result;
  };
  const auto selection = [&](AvenCoreRegularWindowHandle child) {
    const auto current = rows(child);
    const auto space = std::ranges::find_if(current, [](const auto& row) {
      return row.kind == AVEN_WORKSPACE_SPACE &&
             (row.flags & AVEN_WORKSPACE_SELECTED);
    });
    Check(space != current.end(), "Current source Space is missing");
    const auto tab = std::ranges::find_if(current, [&](const auto& row) {
      return row.kind == AVEN_WORKSPACE_TAB && row.container == space->id &&
             (row.flags & AVEN_WORKSPACE_SELECTED);
    });
    return std::pair(space->id, tab == current.end() ? std::string() : tab->id);
  };
  const std::array handles{static_cast<AvenCoreRegularWindowHandle>(nullptr),
                           a.get(), b.get()};
  const std::array scenes{home, work, study};
  const auto all_selections = [&] {
    return std::array{selection(nullptr), selection(a.get()),
                      selection(b.get())};
  };
  const auto initial_selections = all_selections();
  const auto action = [&](AvenCoreRegularWindowHandle child,
                          const std::string& space, int32_t kind,
                          const char* item, const char* anchor,
                          int32_t expected) {
    char* raw = nullptr;
    const auto status = aven_core_workspace_regular_window_sidebar_action(
        owner.get(), child, space.c_str(), kind, item, anchor, &raw);
    String message(raw, aven_core_dispose_string);
    Check(
        status == expected && bool(message) == (expected != AVEN_WORKSPACE_OK),
        "Source-scoped sidebar status/error mismatch");
  };
  const auto ordinary_order = [&](AvenCoreRegularWindowHandle child,
                                  const Scene& scene) {
    std::vector<std::string> result;
    for (const auto& row : rows(child))
      if (row.kind == AVEN_WORKSPACE_REGULAR &&
          std::ranges::find(scene.ordinary, row.id) != scene.ordinary.end())
        result.push_back(row.id);
    return result;
  };
  for (size_t i = 0; i < handles.size(); ++i) {
    const auto child = handles[i];
    const auto& scene = scenes[i];
    const auto flag = [&](int32_t kind, const std::string& id) {
      const auto current = rows(child);
      const auto row = std::ranges::find_if(current, [&](const auto& value) {
        return value.kind == kind && value.id == id;
      });
      Check(row != current.end(), "Expected sidebar row missing");
      return row->flags & AVEN_WORKSPACE_COLLAPSED;
    };
    const auto pins = flag(AVEN_WORKSPACE_SPACE, scene.space);
    action(child, scene.space, AVEN_REGULAR_SIDEBAR_TOGGLE_PINS, nullptr,
           nullptr, AVEN_WORKSPACE_OK);
    Check(flag(AVEN_WORKSPACE_SPACE, scene.space) != pins,
          "Pins must change only the intended source Space");
    // Collapsed pins deliberately omit folder peers from the sidebar
    // projection.
    action(child, scene.space, AVEN_REGULAR_SIDEBAR_TOGGLE_PINS, nullptr,
           nullptr, AVEN_WORKSPACE_OK);
    Check(flag(AVEN_WORKSPACE_SPACE, scene.space) == pins,
          "Pins must restore before observing the folder peer");
    const auto folder = flag(AVEN_WORKSPACE_FOLDER, scene.folder);
    action(child, scene.space, AVEN_REGULAR_SIDEBAR_TOGGLE_FOLDER,
           scene.folder.c_str(), nullptr, AVEN_WORKSPACE_OK);
    Check(flag(AVEN_WORKSPACE_FOLDER, scene.folder) != folder,
          "Folder must change in its source Space");
    action(child, scene.space, AVEN_REGULAR_SIDEBAR_REORDER_BEFORE,
           scene.ordinary[2].c_str(), scene.ordinary[0].c_str(),
           AVEN_WORKSPACE_OK);
    Check(ordinary_order(child, scene) == std::vector{scene.ordinary[2],
                                                      scene.ordinary[0],
                                                      scene.ordinary[1]},
          "Before reorder must use source selection");
    action(child, scene.space, AVEN_REGULAR_SIDEBAR_REORDER_AFTER,
           scene.ordinary[2].c_str(), scene.ordinary[1].c_str(),
           AVEN_WORKSPACE_OK);
    Check(ordinary_order(child, scene) == std::vector{scene.ordinary[0],
                                                      scene.ordinary[1],
                                                      scene.ordinary[2]},
          "After reorder must use source selection");
    const auto saved = Read(path);
    action(child, scene.space, AVEN_REGULAR_SIDEBAR_REORDER_AFTER,
           scene.ordinary[2].c_str(), scene.ordinary[1].c_str(),
           AVEN_WORKSPACE_OK);
    Check(Read(path) == saved && all_selections() == initial_selections,
          "No-op must preserve bytes and every source selection");
    const auto query_before = Read(path);
    for (size_t pin = 0; pin < scene.pins.size(); ++pin) {
      String value(
          aven_core_workspace_regular_window_pinned_return_url(
              owner.get(), child, scene.space.c_str(), scene.pins[pin].c_str()),
          aven_core_dispose_string);
      Check(pin == 0
                ? value && std::string(value.get()) == "https://pin.example/0"
                : !value,
            "Scoped pin return must share away/at-pin/essential/Split policy");
    }
    Check(Read(path) == query_before, "Pin return query must be read-only");
    for (const auto& wrong : scenes)
      if (wrong.space != scene.space) {
        action(child, wrong.space, AVEN_REGULAR_SIDEBAR_TOGGLE_PINS, nullptr,
               nullptr, AVEN_WORKSPACE_INVALID);
        action(child, scene.space, AVEN_REGULAR_SIDEBAR_TOGGLE_FOLDER,
               wrong.folder.c_str(), nullptr, AVEN_WORKSPACE_INVALID);
        action(child, scene.space, AVEN_REGULAR_SIDEBAR_REORDER_BEFORE,
               scene.ordinary[0].c_str(), wrong.ordinary[1].c_str(),
               AVEN_WORKSPACE_INVALID);
        String value(
            aven_core_workspace_regular_window_pinned_return_url(
                owner.get(), child, wrong.space.c_str(), wrong.pins[0].c_str()),
            aven_core_dispose_string);
        Check(!value, "Pin query must refuse a different selected Space");
      }
    action(child, scene.space, -1, nullptr, nullptr, AVEN_WORKSPACE_INVALID);
    action(child, scene.space, AVEN_REGULAR_SIDEBAR_TOGGLE_PINS,
           scene.folder.c_str(), nullptr, AVEN_WORKSPACE_INVALID);
    action(child, scene.space, AVEN_REGULAR_SIDEBAR_TOGGLE_FOLDER,
           scene.folder.c_str(), scene.ordinary[0].c_str(),
           AVEN_WORKSPACE_INVALID);
    action(child, scene.space, AVEN_REGULAR_SIDEBAR_REORDER_BEFORE,
           scene.ordinary[0].c_str(), scene.ordinary[0].c_str(),
           AVEN_WORKSPACE_INVALID);
    action(child, scene.space, AVEN_REGULAR_SIDEBAR_REORDER_BEFORE,
           scene.pins[0].c_str(), scene.ordinary[1].c_str(),
           AVEN_WORKSPACE_INVALID);
    Check(Read(path) == query_before && all_selections() == initial_selections,
          "Rejected requests must preserve bytes/selections");
    const auto drag_before = Read(path);
    action(child, scene.space, AVEN_REGULAR_SIDEBAR_VALIDATE_PLACE_BEFORE,
           scene.ordinary[0].c_str(), scene.pins[0].c_str(), AVEN_WORKSPACE_OK);
    action(child, scene.space, AVEN_REGULAR_SIDEBAR_VALIDATE_PLACE_AFTER,
           scene.ordinary[0].c_str(), scene.pins[2].c_str(), AVEN_WORKSPACE_OK);
    action(child, scene.space, AVEN_REGULAR_SIDEBAR_VALIDATE_PLACE_FOLDER_FIRST,
           scene.ordinary[0].c_str(), scene.folder.c_str(), AVEN_WORKSPACE_OK);
    action(child, scene.space, AVEN_REGULAR_SIDEBAR_VALIDATE_PLACE_BEFORE,
           scene.ordinary[0].c_str(), scene.ordinary[0].c_str(),
           AVEN_WORKSPACE_OK);
    Check(Read(path) == drag_before && all_selections() == initial_selections,
          "New drag capability preflight must preserve every byte/selection");
    const auto contains = [&](int32_t kind, const std::string& id,
                              const std::string& container = "") {
      const auto current = rows(child);
      return std::ranges::any_of(current, [&](const auto& row) {
        return row.kind == kind && row.id == id &&
               (container.empty() || row.container == container);
      });
    };
    action(child, scene.space, AVEN_REGULAR_SIDEBAR_PLACE_BEFORE,
           scene.ordinary[0].c_str(), scene.pins[0].c_str(), AVEN_WORKSPACE_OK);
    Check(contains(AVEN_WORKSPACE_PIN, scene.ordinary[0]),
          "Anchored ordinary-to-pin transfer must retain its UUID");
    const auto pinned_bytes = Read(path);
    action(child, scene.space, AVEN_REGULAR_SIDEBAR_PLACE_BEFORE,
           scene.ordinary[0].c_str(), scene.pins[0].c_str(), AVEN_WORKSPACE_OK);
    Check(Read(path) == pinned_bytes,
          "Equivalent same-section drag must not rewrite Workspace");
    action(child, scene.space, AVEN_REGULAR_SIDEBAR_PLACE_AFTER,
           scene.ordinary[0].c_str(), scene.pins[2].c_str(), AVEN_WORKSPACE_OK);
    Check(contains(AVEN_WORKSPACE_ESSENTIAL, scene.ordinary[0]),
          "Pin-to-Essential placement must keep the same tab identity");
    action(child, scene.space, AVEN_REGULAR_SIDEBAR_PLACE_FOLDER_FIRST,
           scene.ordinary[0].c_str(), scene.folder.c_str(), AVEN_WORKSPACE_OK);
    // Open this existing folder only for its actual row-order projection.
    action(child, scene.space, AVEN_REGULAR_SIDEBAR_TOGGLE_FOLDER,
           scene.folder.c_str(), nullptr, AVEN_WORKSPACE_OK);
    Check(contains(AVEN_WORKSPACE_FOLDER_TAB, scene.ordinary[0], scene.folder),
          "Essential-to-folder placement must use the existing folder");
    action(child, scene.space, AVEN_REGULAR_SIDEBAR_TOGGLE_FOLDER,
           scene.folder.c_str(), nullptr, AVEN_WORKSPACE_OK);
    const auto rejected = Read(path);
    action(child, scene.space, AVEN_REGULAR_SIDEBAR_PLACE_BEFORE,
           scene.ordinary[1].c_str(), scene.pins[3].c_str(),
           AVEN_WORKSPACE_INVALID);
    action(child, scene.space, AVEN_REGULAR_SIDEBAR_PLACE_FOLDER_FIRST,
           scene.ordinary[1].c_str(), scene.pins[0].c_str(),
           AVEN_WORKSPACE_INVALID);
    action(child, scene.space, AVEN_REGULAR_SIDEBAR_VALIDATE_PLACE_BEFORE,
           scene.ordinary[1].c_str(), "not-a-uuid", AVEN_WORKSPACE_INVALID);
    Check(Read(path) == rejected && all_selections() == initial_selections,
          "Split/malformed/foreign-folder drops must leave storage unchanged");
    Check(aven_core_workspace_place_tab_in_window(
              owner.get(), child, AVEN_TAB_PLACEMENT_VALIDATE,
              scene.space.c_str(), scene.ordinary[0].c_str(),
              scene.profile.c_str(), AVEN_WORKSPACE_UNPIN_TAB, "",
              nullptr) == AVEN_WORKSPACE_OK &&
              aven_core_workspace_place_tab_in_window(
                  owner.get(), child, AVEN_TAB_PLACEMENT_COMMIT,
                  scene.space.c_str(), scene.ordinary[0].c_str(),
                  scene.profile.c_str(), AVEN_WORKSPACE_UNPIN_TAB, "",
                  nullptr) == AVEN_WORKSPACE_OK,
          "Existing placement API must support empty ordinary-area drops");
    Check(contains(AVEN_WORKSPACE_REGULAR, scene.ordinary[0]) &&
              all_selections() == initial_selections,
          "Folder-to-ordinary drop must retain all window selections");
  }
  action(other.get(), home.space, 0, nullptr, nullptr, AVEN_WORKSPACE_INVALID);
  action(other.get(), home.space, AVEN_REGULAR_SIDEBAR_PLACE_BEFORE,
         home.ordinary[0].c_str(), home.pins[0].c_str(),
         AVEN_WORKSPACE_INVALID);
  action(a.get(), home.space, AVEN_REGULAR_SIDEBAR_VALIDATE_PLACE_BEFORE,
         home.ordinary[0].c_str(), home.pins[0].c_str(),
         AVEN_WORKSPACE_INVALID);
  action(a.get(), work.space, AVEN_REGULAR_SIDEBAR_PLACE_BEFORE,
         study.ordinary[0].c_str(), work.pins[0].c_str(),
         AVEN_WORKSPACE_INVALID);
  const auto before_private = Read(path);
  int32_t private_status = AVEN_WORKSPACE_INVALID;
  const auto private_window = aven_core_private_window_open(
      owner.get(), nullptr, &private_status, nullptr);
  Check(private_window && private_status == AVEN_WORKSPACE_OK,
        "Private owner must open before regular-drag boundary check");
  action(reinterpret_cast<AvenCoreRegularWindowHandle>(private_window),
         home.space, AVEN_REGULAR_SIDEBAR_PLACE_BEFORE,
         home.ordinary[0].c_str(), home.pins[0].c_str(),
         AVEN_WORKSPACE_INVALID);
  aven_core_private_window_close(private_window);
  Check(Read(path) == before_private,
        "Private-as-regular refusal must not persist private state");
  action(reinterpret_cast<AvenCoreRegularWindowHandle>(owner.get()), home.space,
         0, nullptr, nullptr, AVEN_WORKSPACE_INVALID);
  String wrong(
      aven_core_workspace_regular_window_pinned_return_url(
          owner.get(), other.get(), home.space.c_str(), home.pins[0].c_str()),
      aven_core_dispose_string);
  Check(!wrong, "Foreign pin query must refuse before child dereference");
  constexpr char page[] = "BC000000-0000-0000-0000-000000000001";
  int32_t status = AVEN_WORKSPACE_INVALID;
  String lease(aven_core_regular_window_begin_tab_close(
                   a.get(), work.ordinary[0].c_str(), page, &status, nullptr),
               aven_core_dispose_string);
  Check(lease && status == AVEN_WORKSPACE_OK,
        "Create real competing child close lease");
  action(a.get(), work.space, AVEN_REGULAR_SIDEBAR_REORDER_BEFORE,
         work.ordinary[0].c_str(), work.ordinary[1].c_str(),
         AVEN_WORKSPACE_BUSY);
  action(a.get(), work.space, AVEN_REGULAR_SIDEBAR_VALIDATE_PLACE_BEFORE,
         work.ordinary[0].c_str(), work.pins[0].c_str(), AVEN_WORKSPACE_BUSY);
  action(a.get(), work.space, AVEN_REGULAR_SIDEBAR_PLACE_AFTER,
         work.pins[0].c_str(), work.ordinary[0].c_str(), AVEN_WORKSPACE_BUSY);
  Check(aven_core_regular_window_finish_tab_close(
            a.get(), work.ordinary[0].c_str(), page, lease.get(), 0, nullptr) ==
            AVEN_WORKSPACE_OK,
        "Cancel close lease without changing source");
  const auto before = rows(a.get());
  const auto bytes = Read(path);
  const auto backup = root / "sidebar-save-before.json";
  std::filesystem::rename(path, backup);
  std::filesystem::create_directory(path);
  action(a.get(), work.space, AVEN_REGULAR_SIDEBAR_TOGGLE_PINS, nullptr,
         nullptr, AVEN_WORKSPACE_INVALID);
  action(a.get(), work.space, AVEN_REGULAR_SIDEBAR_PLACE_BEFORE,
         work.ordinary[1].c_str(), work.pins[0].c_str(),
         AVEN_WORKSPACE_INVALID);
  Check(rows(a.get()) == before && Read(backup) == bytes &&
            all_selections() == initial_selections,
        "Save failure must preserve live state, selections and durable bytes");
  std::filesystem::remove(path);
  std::filesystem::rename(backup, path);
  const auto stale = b.get();
  b.reset();
  action(stale, study.space, 0, nullptr, nullptr, AVEN_WORKSPACE_INVALID);
  String closed(
      aven_core_workspace_regular_window_pinned_return_url(
          owner.get(), stale, study.space.c_str(), study.pins[0].c_str()),
      aven_core_dispose_string);
  Check(!closed, "Closed child must refuse without dereference");
}

int main(int argc, char** argv) {
  Check(argc == 2 ||
            (argc == 3 &&
             (std::string_view(argv[2]) == "search-providers" ||
              std::string_view(argv[2]) == "regular-window-layout" ||
              std::string_view(argv[2]) == "regular-window-sidebar" ||
              std::string_view(argv[2]) == "regular-window-selection-space" ||
              std::string_view(argv[2]) == "regular-window-selection-tab")),
        "Provide an empty temporary directory and optional search-providers "
        "case");
  const auto root = std::filesystem::absolute(argv[1]);
  Check(std::filesystem::is_directory(root) && std::filesystem::is_empty(root),
        "Use an empty test directory");
  if (argc == 3 &&
      (std::string_view(argv[2]) == "regular-window-selection-space" ||
       std::string_view(argv[2]) == "regular-window-selection-tab")) {
    CheckRegularWindowSelectionPersistence(
        root, std::string_view(argv[2]) == "regular-window-selection-tab");
    std::cout << "Persisted regular-window selection C ABI checks passed\n";
    return 0;
  }
  if (argc == 3 && std::string_view(argv[2]) == "regular-window-layout") {
    CheckRegularWindowLayout(root);
    std::cout
        << "Regular-window layout and shared page-host C ABI checks passed\n";
    return 0;
  }
  if (argc == 3 && std::string_view(argv[2]) == "regular-window-sidebar") {
    CheckRegularWindowSidebar(root);
    std::cout << "Source-scoped regular-window sidebar C ABI checks passed\n";
    return 0;
  }
  CheckCommandProvider(root);
  CheckSearchProviderSettings(root);
  if (argc == 3) {
    std::cout << "Command provider and search-provider transaction ABI checks "
                 "passed\n";
    return 0;
  }
  CheckNativeProfileSearch(root);
  CheckNavigationProfiles(root);
  CheckNavigationShortcuts(root);
  CheckFindAction();
  CheckPageActionPresentation();
  CheckDownloads(root);
  CheckCommandHistory(root);
  CheckSplitGroups(root);
  CheckSplitCommands(root);
  CheckLinkPresentation(root);
  CheckQuickViewLifecycle(root);
  CheckQuickViewPromotion(root);
  CheckWindowQuickView(root);
  CheckBlankGlance(root);
  CheckRecentTabs(root);
  CheckBrowserPreferences(root);
  CheckArchive(root);
  CheckPrimaryWindowPlacement(root);
  CheckOrdinaryTabReorder(root);
  CheckRegularWindowSelection(root);
  CheckRegularWindowNavigation(root);
  CheckRegularWindowTabClose(root);
  CheckPrimaryUnloadedPinClose(root);
  CheckPrivateWindow(root);
  CheckWebsiteProfileSettings(root);
  CheckProfileReplacement(root);
  const auto path = root / std::filesystem::path(u8"Workspace caf\u00E9.json");
  std::string error;
  auto workspace = Workspace::Open(path, error);
  Check(workspace.has_value(), "Workspace did not open");
  Check(std::filesystem::is_regular_file(path),
        "Initial workspace was not saved");
  int32_t status = -1;
  const auto encoded = path.u8string();
  auto duplicate = aven_core_workspace_open(
      reinterpret_cast<const char*>(encoded.c_str()), &status, nullptr);
  Check(!duplicate && status == AVEN_WORKSPACE_BUSY,
        "Concurrent writer must be rejected");

  const auto personal = Find(*workspace, WorkspaceRowKind::kSpace);
  const auto profile = Find(*workspace, WorkspaceRowKind::kProfile);
  Check(personal && personal->selected() && personal->title == "Personal",
        "Initial Personal Space missing");
  Check(profile && personal->profile_id == profile->id,
        "Default effective profile missing");

  const auto a = Change(*workspace, WorkspaceAction::kAddTab, {},
                        "https://example.org/first", "First");
  const auto b = Change(*workspace, WorkspaceAction::kAddTab, {},
                        "https://example.org/second", "Second");
  Change(*workspace, WorkspaceAction::kMakeEssential, a);
  const auto folder =
      Change(*workspace, WorkspaceAction::kAddFolder, {}, "Project pins");
  Change(*workspace, WorkspaceAction::kMoveTabToFolder, b, folder);
  Check(Find(*workspace, WorkspaceRowKind::kEssential, a).has_value(),
        "Essential projection missing");
  const auto grouped = Find(*workspace, WorkspaceRowKind::kFolderTab, b);
  Check(grouped && grouped->container_id == folder && grouped->selected(),
        "Folder tab projection missing");
  Change(*workspace, WorkspaceAction::kToggleFolder, folder);
  Check(!Find(*workspace, WorkspaceRowKind::kFolderTab, b) &&
            Find(*workspace, WorkspaceRowKind::kTab, b).has_value(),
        "Collapsing a folder must preserve its tab identity");
  Change(*workspace, WorkspaceAction::kToggleFolder, folder);

  const auto work = Change(*workspace, WorkspaceAction::kAddSpace, {}, "Work");
  auto style = workspace->GetSpaceStyle(work);
  Check(style && style->effective_opacity == 0.45 &&
            style->appearance == SpaceAppearance::kAutomatic,
        "Missing initial Space style and inherited opacity");
  style->name = "Project work";
  style->symbol = "briefcase.fill";
  style->appearance = SpaceAppearance::kDark;
  style->opacity = 0.6;
  style->grain = 0.2;
  style->gradient = SpaceGradientStyle{3, 0.25, 0.2, 0.8, 0, 0};
  Check(static_cast<bool>(workspace->EditSpace(work, *style)),
        "Space identity and theme should save together");
  style->tint = "#AF906B";
  Check(!workspace->EditSpace(work, *style),
        "Conflicting solid color and gradient must be rejected");
  const auto c = Change(*workspace, WorkspaceAction::kAddTab, {},
                        "https://example.org/third");
  Check(!Find(*workspace, WorkspaceRowKind::kEssential, a),
        "Inactive Spaces must not project sidebar rows");
  Change(*workspace, WorkspaceAction::kSelectSpace, personal->id);
  Check(Find(*workspace, WorkspaceRowKind::kTab, b)->selected(),
        "Per-Space selection must survive a switch");
  Change(*workspace, WorkspaceAction::kSetSidebarPosition, {}, "right");
  Change(*workspace, WorkspaceAction::kSetSidebarVisible, {}, "false");
  workspace.reset();
  workspace = Workspace::Open(path, error);
  Check(workspace.has_value(), "Saved Workspace could not reopen");
  Check(Find(*workspace, WorkspaceRowKind::kSpace, personal->id)->selected(),
        "Active Space did not persist");
  Check(Find(*workspace, WorkspaceRowKind::kTab, c)->container_id == work,
        "Tab moved across Spaces on reopen");
  style = workspace->GetSpaceStyle(work);
  Check(
      style && style->name == "Project work" &&
          style->symbol == "briefcase.fill" &&
          style->appearance == SpaceAppearance::kDark &&
          style->effective_opacity == 0.6 && style->effective_grain == 0.2 &&
          style->gradient && style->gradient->count == 3 &&
          style->gradient->second_hue == 0.65 &&
          style->gradient->third_hue == 0.85,
      "Space identity, material overrides, and hue projection did not persist");
  const auto sidebar = Find(*workspace, WorkspaceRowKind::kSidebar);
  Check(sidebar && (sidebar->flags & WorkspaceRow::kRight) &&
            !(sidebar->flags & WorkspaceRow::kVisible),
        "Sidebar preferences did not persist");

  Change(*workspace, WorkspaceAction::kUpdateTab, b,
         "https://example.org/different", "Changed");
  Change(*workspace, WorkspaceAction::kCloseTab, b);
  const auto reset_pin = Find(*workspace, WorkspaceRowKind::kTab, b);
  Check(reset_pin && reset_pin->url == "https://example.org/second" &&
            !reset_pin->selected(),
        "Closing a pin must retain it and reset its destination");
  Change(*workspace, WorkspaceAction::kCloseTab, c);
  Check(!Find(*workspace, WorkspaceRowKind::kTab, c),
        "Ordinary tab must be removed on close");
  Check(Read(path).find("\"archivedTabs\"") != std::string::npos,
        "Ordinary tab must be archived in the native Workspace schema");

  Change(*workspace, WorkspaceAction::kSelectTab, a);
  auto command = workspace->NewCommandBar(false);
  Check(static_cast<bool>(command), "Command session did not open");
  auto results = command.rows();
  Check(results.size() == 2 && results[0].kind == CommandBarRowKind::kOpenTab &&
            results[0].id == b && results[0].selected &&
            results[1].kind == CommandBarRowKind::kClosedTab &&
            results[1].id == c,
        "Blank command results must exclude selected tab and rank open before "
        "closed");
  command.MoveSelection(1);
  results = command.rows();
  Check(results[1].selected, "Command selection should move with arrows");
  auto submission = command.Submit();
  Check(submission.kind == CommandBarSubmissionKind::kNavigate &&
            submission.value == "https://example.org/third",
        "Closed result should navigate to its preserved URL");
  submission = command.Submit(0);
  Check(submission.kind == CommandBarSubmissionKind::kSelectTab &&
            submission.value == b,
        "Open result should select its stable tab ID");
  command.SetQuery("example.org/third");
  results = command.rows();
  Check(
      results.size() == 1 && results[0].kind == CommandBarRowKind::kNavigation,
      "Direct address should suppress duplicate closed destination");
  command.SetQuery("javascript:alert(1)");
  results = command.rows();
  Check(results.size() == 1 && !results[0].enabled &&
            command.Submit().kind == CommandBarSubmissionKind::kNone,
        "Invalid address must not submit");
  command.SetQuery("Second");
  results = command.rows();
  Check(results.size() == 2 &&
            results[0].kind == CommandBarRowKind::kNavigation &&
            results[1].kind == CommandBarRowKind::kOpenTab,
        "Direct result should precede matching live tabs");
  Change(*workspace, WorkspaceAction::kRenameTab, b, "New name");
  Check(command.Submit(1).kind == CommandBarSubmissionKind::kNone,
        "A stale result index must not activate a different tab");
  auto editing = workspace->NewCommandBar(true);
  results = editing.rows();
  Check(!results.empty() && results[0].title == "https://example.org/first",
        "Current-tab command mode must prefill the selected URL");
  Change(*workspace, WorkspaceAction::kSelectSpace, work);
  Check(editing.rows().empty() &&
            editing.Submit().kind == CommandBarSubmissionKind::kNone,
        "Changing Spaces must invalidate old command context");

  const auto old = Read(path);
  const auto moved = root / "old-workspace.json";
  std::filesystem::rename(path, moved);
  std::filesystem::create_directory(path);
  const auto failure =
      workspace->Apply(WorkspaceAction::kAddSpace, {}, "Failed");
  Check(!failure && !failure.error.empty(),
        "Write failure must surface an error");
  const auto rows = workspace->rows();
  Check(std::none_of(
            rows.begin(), rows.end(),
            [](const WorkspaceRow& row) { return row.title == "Failed"; }),
        "Failed write must not update live Workspace");
  Check(Read(moved) == old, "Failed write must preserve previous data");
  workspace.reset();

  const auto corrupt = root / "corrupt.json";
  std::ofstream(corrupt) << "{bad json";
  Check(!Workspace::Open(corrupt, error) && !error.empty(),
        "Corrupt workspace must fail closed");
  Check(Read(corrupt) == "{bad json", "Corrupt file must remain untouched");
}
