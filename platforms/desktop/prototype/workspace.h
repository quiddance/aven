#ifndef AVEN_DESKTOP_PROTOTYPE_WORKSPACE_H_
#define AVEN_DESKTOP_PROTOTYPE_WORKSPACE_H_

#include <filesystem>
#include <array>
#include <initializer_list>
#include <limits>
#include <memory>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <type_traits>
#include <vector>

#include "aven_core_bridge.h"

namespace aven::desktop {

inline AvenCoreFindAction ResolveFindAction(std::string_view query,
                                            bool forward,
                                            bool next) {
  if (query.find('\0') != query.npos)
    return AVEN_FIND_STOP;
  return static_cast<AvenCoreFindAction>(
      aven_core_find_action(std::string(query).c_str(), forward, next));
}

enum class WorkspaceStatus {
  kOk = AVEN_WORKSPACE_OK,
  kInvalid = AVEN_WORKSPACE_INVALID,
  kUnsupported = AVEN_WORKSPACE_UNSUPPORTED,
  kIOError = AVEN_WORKSPACE_IO_ERROR,
  kBusy = AVEN_WORKSPACE_BUSY,
};

enum class BrowserPreference {
  kShowFullURL = AVEN_BROWSER_PREF_SHOW_FULL_URL,
  kQuickViewShiftClick = AVEN_BROWSER_PREF_QUICK_VIEW_SHIFT_CLICK,
};

enum class WorkspaceRowKind {
  kSidebar = AVEN_WORKSPACE_SIDEBAR,
  kProfile = AVEN_WORKSPACE_PROFILE,
  kSpace = AVEN_WORKSPACE_SPACE,
  kTab = AVEN_WORKSPACE_TAB,
  kEssential = AVEN_WORKSPACE_ESSENTIAL,
  kPin = AVEN_WORKSPACE_PIN,
  kFolder = AVEN_WORKSPACE_FOLDER,
  kFolderTab = AVEN_WORKSPACE_FOLDER_TAB,
  kDivider = AVEN_WORKSPACE_DIVIDER,
  kNewTab = AVEN_WORKSPACE_NEW_TAB,
  kRegular = AVEN_WORKSPACE_REGULAR,
};

struct WorkspaceRow {
  enum Flag : uint32_t {
    kSelected = AVEN_WORKSPACE_SELECTED,
    kCollapsed = AVEN_WORKSPACE_COLLAPSED,
    kPinned = AVEN_WORKSPACE_PINNED,
    kUnsupportedNavigation = AVEN_WORKSPACE_UNSUPPORTED_NAVIGATION,
    kVisible = AVEN_WORKSPACE_VISIBLE,
    kRight = AVEN_WORKSPACE_RIGHT,
    kDefaultProfile = AVEN_WORKSPACE_DEFAULT_PROFILE,
  };

  WorkspaceRowKind kind;
  std::string id;
  std::string container_id;
  std::string profile_id;
  std::string title;
  std::string url;
  std::string icon;
  uint32_t flags;

  bool selected() const { return flags & kSelected; }
};

struct WebsiteProfileRule {
  std::string host;
  std::string profile_id;
};

enum class WorkspaceAction {
  kAddSpace = AVEN_WORKSPACE_ADD_SPACE,
  kSelectSpace = AVEN_WORKSPACE_SELECT_SPACE,
  kAddTab = AVEN_WORKSPACE_ADD_TAB,
  kSelectTab = AVEN_WORKSPACE_SELECT_TAB,
  kUpdateTab = AVEN_WORKSPACE_UPDATE_TAB,
  kCloseTab = AVEN_WORKSPACE_CLOSE_TAB,
  kAddFolder = AVEN_WORKSPACE_ADD_FOLDER,
  kToggleFolder = AVEN_WORKSPACE_TOGGLE_FOLDER,
  kTogglePins = AVEN_WORKSPACE_TOGGLE_PINS,
  kPinTab = AVEN_WORKSPACE_PIN_TAB,
  kUnpinTab = AVEN_WORKSPACE_UNPIN_TAB,
  kMakeEssential = AVEN_WORKSPACE_MAKE_ESSENTIAL,
  kMoveTabToFolder = AVEN_WORKSPACE_MOVE_TAB_TO_FOLDER,
  kRenameTab = AVEN_WORKSPACE_RENAME_TAB,
  kSetSidebarVisible = AVEN_WORKSPACE_SET_SIDEBAR_VISIBLE,
  kSetSidebarPosition = AVEN_WORKSPACE_SET_SIDEBAR_POSITION,
  kReturnToPinnedURL = AVEN_WORKSPACE_RETURN_TO_PINNED_URL,
  kAddProfile = AVEN_WORKSPACE_ADD_PROFILE,
  kAddTabToSplit = AVEN_WORKSPACE_ADD_TAB_TO_SPLIT,
  kDetachSplitPane = AVEN_WORKSPACE_DETACH_SPLIT_PANE,
  kDissolveSplit = AVEN_WORKSPACE_DISSOLVE_SPLIT,
  kSetSplitLayout = AVEN_WORKSPACE_SET_SPLIT_LAYOUT,
  kOpenInSplit = AVEN_WORKSPACE_OPEN_IN_SPLIT,
};

enum class SplitLayout {
  kSideBySide = AVEN_SPLIT_SIDE_BY_SIDE,
  kStacked = AVEN_SPLIT_STACKED,
  kColumns = AVEN_SPLIT_COLUMNS,
  kLeadingColumn = AVEN_SPLIT_LEADING_COLUMN,
  kTrailingColumn = AVEN_SPLIT_TRAILING_COLUMN,
  kTopRow = AVEN_SPLIT_TOP_ROW,
  kBottomRow = AVEN_SPLIT_BOTTOM_ROW,
  kGrid = AVEN_SPLIT_GRID,
};

struct SplitGroup {
  std::string id;
  std::string anchor_id;
  SplitLayout layout;
  std::vector<std::string> pane_ids;
  std::string selected_tab_id;
};

enum class NavigationProfileDecision {
  kInvalid = AVEN_NAVIGATION_PROFILE_INVALID,
  kAllowed = AVEN_NAVIGATION_PROFILE_ALLOWED,
  kProfileMismatch = AVEN_NAVIGATION_PROFILE_MISMATCH,
};

enum class LinkPresentationDecision {
  kNone = AVEN_LINK_PRESENTATION_NONE,
  kQuickView = AVEN_LINK_PRESENTATION_QUICK_VIEW,
  kGlance = AVEN_LINK_PRESENTATION_GLANCE,
  kProfileMismatch = AVEN_LINK_PRESENTATION_PROFILE_MISMATCH,
};

enum LinkPresentationFlags : uint32_t {
  kShiftOnly = AVEN_LINK_SHIFT_ONLY,
  kNoModifiers = AVEN_LINK_NO_MODIFIERS,
  kOpensNewPage = AVEN_LINK_OPENS_NEW_PAGE,
  kFromContextMenu = AVEN_LINK_FROM_CONTEXT_MENU,
  kGlanceChord = AVEN_LINK_GLANCE_CHORD,
};

enum class NavigationShortcut {
  kNextTab = AVEN_SHORTCUT_NEXT_TAB,
  kPreviousTab = AVEN_SHORTCUT_PREVIOUS_TAB,
  kLastTab = AVEN_SHORTCUT_LAST_TAB,
  kNumberedTab = AVEN_SHORTCUT_NUMBERED_TAB,
  kNextSpace = AVEN_SHORTCUT_NEXT_SPACE,
  kPreviousSpace = AVEN_SHORTCUT_PREVIOUS_SPACE,
  kNumberedSpace = AVEN_SHORTCUT_NUMBERED_SPACE,
};

enum class NavigationShortcutTarget {
  kNone = AVEN_SHORTCUT_TARGET_NONE,
  kTab = AVEN_SHORTCUT_TARGET_TAB,
  kSpace = AVEN_SHORTCUT_TARGET_SPACE,
};

struct NavigationShortcutResult {
  NavigationShortcutTarget target;
  std::string id;
  bool focus;
};

struct WorkspaceResult {
  std::string id;
  std::string error;
  WorkspaceStatus status;

  explicit operator bool() const { return status == WorkspaceStatus::kOk; }
};

struct ArchiveRow {
  std::string id;
  std::string title;
  std::string host;
  std::string profile_id;
  double closed_at;
  bool restorable;
};

struct ArchiveRestorePlan {
  std::string profile_id;
  std::string url;
  WorkspaceStatus status;

  explicit operator bool() const { return status == WorkspaceStatus::kOk; }
};

enum class CommandBarRowKind {
  kProvider = AVEN_COMMAND_PROVIDER,
  kNavigation = AVEN_COMMAND_NAVIGATION,
  kOpenTab = AVEN_COMMAND_OPEN_TAB,
  kClosedTab = AVEN_COMMAND_CLOSED_TAB,
  kHistory = AVEN_COMMAND_HISTORY,
};

struct CommandBarRow {
  CommandBarRowKind kind;
  std::string id;
  std::string title;
  std::string detail;
  std::string action;
  bool selected;
  bool enabled;
};

struct CommandHistoryRequest {
  std::string token;
  std::string profile_id;
  std::string query;
};

struct CommandHistoryMatch {
  std::string url;
  std::string title;
  double visited;
};

enum class CommandBarSubmissionKind {
  kNone = AVEN_COMMAND_NONE,
  kProvider = AVEN_COMMAND_USE_PROVIDER,
  kNavigate = AVEN_COMMAND_NAVIGATE,
  kNavigateNewTab = AVEN_COMMAND_NAVIGATE_NEW_TAB,
  kSelectTab = AVEN_COMMAND_SELECT_TAB,
};

struct CommandBarSubmission {
  CommandBarSubmissionKind kind;
  std::string value;
};

enum class SplitCommandSubmissionKind {
  kNone = AVEN_SPLIT_COMMAND_NONE,
  kProvider = AVEN_SPLIT_COMMAND_USE_PROVIDER,
  kCommitted = AVEN_SPLIT_COMMAND_COMMITTED,
};

struct SplitCommandSubmission {
  SplitCommandSubmissionKind kind;
  std::string value;
};

enum class SpaceAppearance {
  kAutomatic = AVEN_SPACE_AUTOMATIC,
  kLight = AVEN_SPACE_LIGHT,
  kDark = AVEN_SPACE_DARK,
};

struct SpaceGradientStyle {
  int32_t count;
  double hue;
  double spread;
  double saturation;
  double second_hue;
  double third_hue;
};

struct SpaceStyle {
  std::string name;
  std::string symbol;
  std::string tint;
  SpaceAppearance appearance;
  std::optional<double> opacity;
  std::optional<double> grain;
  double effective_opacity;
  double effective_grain;
  std::optional<SpaceGradientStyle> gradient;
};

class CommandBarSession {
 public:
  explicit operator bool() const { return !!handle_; }

  void SetQuery(std::string_view query) {
    if (query.find('\0') != query.npos)
      return;
    aven_core_command_set_query(handle_.get(), std::string(query).c_str());
  }

  void ClearProvider() { aven_core_command_clear_provider(handle_.get()); }

  std::string provider_name() const {
    return TakeString(aven_core_command_provider_name(handle_.get()));
  }

  std::optional<CommandHistoryRequest> BeginHistory() {
    char* profile = nullptr;
    char* query = nullptr;
    char* token =
        aven_core_command_begin_history(handle_.get(), &profile, &query);
    if (!token)
      return std::nullopt;
    return CommandHistoryRequest{TakeString(token), TakeString(profile),
                                 TakeString(query)};
  }

  bool FinishHistory(
      const CommandHistoryRequest& request,
      std::optional<std::span<const CommandHistoryMatch>> matches) {
    constexpr size_t kMaxHistoryMatches = 20;
    std::array<const char*, kMaxHistoryMatches> urls;
    std::array<const char*, kMaxHistoryMatches> titles;
    std::array<double, kMaxHistoryMatches> visited;
    if (request.token.find('\0') != request.token.npos ||
        request.profile_id.find('\0') != request.profile_id.npos ||
        (matches && matches->size() > kMaxHistoryMatches)) {
      return false;
    }
    for (size_t index = 0; matches && index < matches->size(); ++index) {
      const auto& match = (*matches)[index];
      urls[index] =
          match.url.find('\0') == match.url.npos ? match.url.c_str() : nullptr;
      titles[index] = match.title.find('\0') == match.title.npos
                          ? match.title.c_str()
                          : nullptr;
      visited[index] = match.visited;
    }
    return aven_core_command_finish_history(
               handle_.get(), request.token.c_str(), request.profile_id.c_str(),
               urls.data(), titles.data(), visited.data(),
               matches ? static_cast<int32_t>(matches->size()) : -1) != 0;
  }

  bool history_unavailable() const {
    return aven_core_command_history_unavailable(handle_.get()) != 0;
  }

  void MoveSelection(int offset) {
    aven_core_command_move_selection(handle_.get(), offset);
  }

  std::vector<CommandBarRow> rows() const {
    std::vector<CommandBarRow> rows;
    aven_core_command_visit(
        handle_.get(), &rows,
        [](void* context, int32_t kind, const char* id, const char* title,
           const char* detail, const char* action, int32_t selected,
           int32_t enabled) {
          static_cast<std::vector<CommandBarRow>*>(context)->push_back(
              {static_cast<CommandBarRowKind>(kind), id, title, detail, action,
               selected != 0, enabled != 0});
        });
    return rows;
  }

  CommandBarSubmission Submit(std::optional<size_t> index = {},
                              bool provider_only = false) {
    if (index &&
        *index > static_cast<uint64_t>((std::numeric_limits<int64_t>::max)()))
      return {CommandBarSubmissionKind::kNone, {}};
    int32_t kind = AVEN_COMMAND_NONE;
    char* result = aven_core_command_submit(
        handle_.get(), index ? static_cast<int64_t>(*index) : -1, provider_only,
        &kind);
    return {static_cast<CommandBarSubmissionKind>(kind), TakeString(result)};
  }

  SplitCommandSubmission SubmitSplit(std::optional<size_t> index = {},
                                     bool provider_only = false) {
    if (index &&
        *index > static_cast<uint64_t>((std::numeric_limits<int64_t>::max)()))
      return {SplitCommandSubmissionKind::kNone, {}};
    int32_t kind = AVEN_SPLIT_COMMAND_NONE;
    char* result = aven_core_command_submit_split(
        handle_.get(), index ? static_cast<int64_t>(*index) : -1, provider_only,
        &kind);
    return {static_cast<SplitCommandSubmissionKind>(kind), TakeString(result)};
  }

 private:
  friend class Workspace;
  friend class RegularWindow;
  friend class PrivateWindow;
  friend class Glance;

  explicit CommandBarSession(AvenCoreCommandBarHandle handle)
      : handle_(handle, aven_core_command_close) {}

  static std::string TakeString(char* value) {
    const std::unique_ptr<char, decltype(&aven_core_dispose_string)> owned(
        value, aven_core_dispose_string);
    return owned ? owned.get() : "";
  }

  std::unique_ptr<void, decltype(&aven_core_command_close)> handle_;
};

struct RecentTabRow {
  std::string tab_id;
  std::string space_id;
  std::string profile_id;
  std::string title;
  std::string space_title;
  bool highlighted;
};

class RecentTabsSession {
 public:
  explicit operator bool() const { return static_cast<bool>(handle_); }

  bool Advance(bool backward = false) {
    return aven_core_recent_tabs_advance(handle_.get(), backward) != 0;
  }

  std::vector<RecentTabRow> rows() const {
    std::vector<RecentTabRow> rows;
    aven_core_recent_tabs_visit(
        handle_.get(), &rows,
        [](void* context, const char* tab_id, const char* space_id,
           const char* profile_id, const char* title, const char* space_title,
           int32_t highlighted) {
          static_cast<std::vector<RecentTabRow>*>(context)->push_back(
              {tab_id, space_id, profile_id, title, space_title,
               highlighted != 0});
        });
    return rows;
  }

  std::string Choice(std::string_view tab_id = {}) const {
    if (tab_id.find('\0') != tab_id.npos)
      return {};
    const std::unique_ptr<char, decltype(&aven_core_dispose_string)> selected(
        aven_core_recent_tabs_choice(handle_.get(),
                                     std::string(tab_id).c_str()),
        aven_core_dispose_string);
    return selected ? selected.get() : "";
  }

  bool RemoveClosedTab(std::string_view tab_id) {
    return tab_id.find('\0') == tab_id.npos &&
           aven_core_recent_tabs_remove_closed_tab(
               handle_.get(), std::string(tab_id).c_str()) != 0;
  }

 private:
  friend class Workspace;

  explicit RecentTabsSession(AvenCoreRecentTabsHandle handle)
      : handle_(handle, aven_core_recent_tabs_close) {}

  std::unique_ptr<void, decltype(&aven_core_recent_tabs_close)> handle_;
};

namespace internal {

inline void VisitWorkspaceRow(void* context,
                              int32_t kind,
                              const char* id,
                              const char* container_id,
                              const char* profile_id,
                              const char* title,
                              const char* url,
                              const char* icon,
                              uint32_t flags) {
  static_cast<std::vector<WorkspaceRow>*>(context)->push_back(
      {static_cast<WorkspaceRowKind>(kind), id, container_id, profile_id, title,
       url, icon, flags});
}

inline void VisitSplitPane(void* context,
                           const char* id,
                           const char* anchor_id,
                           int32_t layout,
                           const char* selected_tab_id,
                           const char* pane_id,
                           int32_t pane_index) {
  auto& groups = *static_cast<std::vector<SplitGroup>*>(context);
  if (pane_index == 0)
    groups.push_back(
        {id, anchor_id, static_cast<SplitLayout>(layout), {}, selected_tab_id});
  groups.back().pane_ids.emplace_back(pane_id);
}

}  // namespace internal

class RegularWindow {
 public:
  explicit operator bool() const { return !!handle_; }

  std::vector<WorkspaceRow> rows() const {
    std::vector<WorkspaceRow> rows;
    aven_core_regular_window_visit(handle_.get(), &rows,
                                   internal::VisitWorkspaceRow);
    return rows;
  }

  std::vector<SplitGroup> split_groups() const {
    std::vector<SplitGroup> groups;
    aven_core_regular_window_visit_splits(handle_.get(), &groups,
                                          internal::VisitSplitPane);
    return groups;
  }

  WorkspaceResult Select(WorkspaceAction action, const std::string& id) {
    char* error = nullptr;
    const auto status = aven_core_regular_window_select(
        handle_.get(), static_cast<int32_t>(action), id.c_str(), &error);
    return {{},
            CommandBarSession::TakeString(error),
            static_cast<WorkspaceStatus>(status)};
  }

  WorkspaceResult ApplyNavigation(WorkspaceAction action,
                                  const std::string& id,
                                  const std::string& url,
                                  const std::string& title,
                                  const std::string& context_profile_id) {
    char* error = nullptr;
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* result = aven_core_regular_window_apply(
        handle_.get(), static_cast<int32_t>(action), id.c_str(), url.c_str(),
        title.c_str(), context_profile_id.c_str(), &status, &error);
    return {CommandBarSession::TakeString(result),
            CommandBarSession::TakeString(error),
            static_cast<WorkspaceStatus>(status)};
  }

  NavigationProfileDecision CheckNavigationProfile(
      const std::string& url,
      const std::string& context_profile_id,
      std::string_view tab_id) const {
    if (url.find('\0') != url.npos ||
        context_profile_id.find('\0') != context_profile_id.npos ||
        tab_id.find('\0') != tab_id.npos) {
      return NavigationProfileDecision::kInvalid;
    }
    const std::string tab(tab_id);
    return static_cast<NavigationProfileDecision>(
        aven_core_regular_window_check_navigation_profile(
            handle_.get(), url.c_str(), context_profile_id.c_str(),
            tab.empty() ? nullptr : tab.c_str()));
  }

  CommandBarSession NewCommandBar(bool edit_current) {
    return CommandBarSession(
        aven_core_regular_window_command_open(handle_.get(), edit_current));
  }

 private:
  friend class Workspace;

  explicit RegularWindow(AvenCoreRegularWindowHandle handle)
      : handle_(handle, aven_core_regular_window_close) {}

  std::unique_ptr<std::remove_pointer_t<AvenCoreRegularWindowHandle>,
                  decltype(&aven_core_regular_window_close)>
      handle_;
};

class PrivateWindow {
 public:
  explicit operator bool() const {
    return handle_ && !generation_.empty() && !parent_profile_id_.empty();
  }

  const std::string& parent_profile_id() const { return parent_profile_id_; }

  std::vector<WorkspaceRow> rows() const {
    std::vector<WorkspaceRow> rows;
    aven_core_private_window_visit(handle_.get(), &rows,
                                   internal::VisitWorkspaceRow);
    return rows;
  }

  WorkspaceResult Apply(WorkspaceAction action,
                        const std::string& id,
                        const std::string& value,
                        const std::string& title = {}) {
    if (id.find('\0') != id.npos || value.find('\0') != value.npos ||
        title.find('\0') != title.npos)
      return {{}, {}, WorkspaceStatus::kInvalid};
    char* error = nullptr;
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* result = aven_core_private_window_apply(
        handle_.get(), generation_.c_str(), static_cast<int32_t>(action),
        id.c_str(), value.c_str(), title.c_str(), &status, &error);
    return {CommandBarSession::TakeString(result),
            CommandBarSession::TakeString(error),
            static_cast<WorkspaceStatus>(status)};
  }

  NavigationProfileDecision CheckNavigation(const std::string& url,
                                           const std::string& tab_id) const {
    if (url.find('\0') != url.npos || tab_id.find('\0') != tab_id.npos)
      return NavigationProfileDecision::kInvalid;
    return static_cast<NavigationProfileDecision>(
        aven_core_private_window_check_navigation(
            handle_.get(), generation_.c_str(), url.c_str(),
            tab_id.empty() ? nullptr : tab_id.c_str()));
  }

  CommandBarSession NewCommandBar(bool edit_current) {
    return CommandBarSession(
        aven_core_private_window_command_open(handle_.get(), edit_current));
  }

 private:
  friend class Workspace;

  explicit PrivateWindow(AvenCorePrivateWindowHandle handle)
      : handle_(handle, aven_core_private_window_close) {
    char* generation = nullptr;
    char* parent = nullptr;
    if (aven_core_private_window_identity(handle_.get(), &generation,
                                         &parent) == AVEN_WORKSPACE_OK) {
      generation_ = CommandBarSession::TakeString(generation);
      parent_profile_id_ = CommandBarSession::TakeString(parent);
    }
  }

  std::unique_ptr<std::remove_pointer_t<AvenCorePrivateWindowHandle>,
                  decltype(&aven_core_private_window_close)>
      handle_;
  std::string generation_;
  std::string parent_profile_id_;
};

class Glance {
 public:
  Glance(Glance&&) = default;
  Glance& operator=(Glance&&) = default;

  const std::string& id() const { return id_; }
  const std::string& generation() const { return generation_; }
  const std::string& profile() const { return profile_; }

  std::string Resolve(std::string_view input,
                      std::string_view actual_profile) const {
    if (input.find('\0') != input.npos ||
        actual_profile.find('\0') != actual_profile.npos) {
      return {};
    }
    const auto handle = workspace_.lock();
    int32_t kind = AVEN_CORE_INVALID_NAVIGATION;
    return CommandBarSession::TakeString(
        aven_core_workspace_resolve_glance_input(
            handle.get(), id_.c_str(), generation_.c_str(),
            std::string(actual_profile).c_str(), std::string(input).c_str(),
            &kind));
  }

  NavigationProfileDecision Check(std::string_view url,
                                  std::string_view actual_profile) const {
    if (url.find('\0') != url.npos ||
        actual_profile.find('\0') != actual_profile.npos) {
      return NavigationProfileDecision::kInvalid;
    }
    const auto handle = workspace_.lock();
    return static_cast<NavigationProfileDecision>(
        aven_core_workspace_check_glance_navigation(
            handle.get(), id_.c_str(), generation_.c_str(),
            std::string(actual_profile).c_str(), std::string(url).c_str()));
  }

  std::string RequestClose() const {
    const auto handle = workspace_.lock();
    return CommandBarSession::TakeString(
        aven_core_workspace_request_glance_close(handle.get(), id_.c_str(),
                                                 generation_.c_str()));
  }

  bool FinishClose(std::string_view token, bool closed) const {
    if (token.find('\0') != token.npos)
      return false;
    const auto handle = workspace_.lock();
    return aven_core_workspace_finish_glance_close(
               handle.get(), id_.c_str(), generation_.c_str(),
               std::string(token).c_str(), closed) != 0;
  }

  bool Discard() const {
    const auto handle = workspace_.lock();
    return aven_core_workspace_discard_glance(handle.get(), id_.c_str(),
                                              generation_.c_str()) != 0;
  }

 private:
  friend class Workspace;

  Glance(const std::shared_ptr<void>& workspace,
         std::string id,
         std::string_view profile,
         std::string_view generation)
      : workspace_(workspace),
        id_(std::move(id)),
        profile_(profile),
        generation_(generation) {}

  // Releasing the native wrapper is not a close callback.
  std::weak_ptr<void> workspace_;
  std::string id_;
  std::string profile_;
  std::string generation_;
};

struct PrimaryWindowFrame {
  double x = 0;
  double y = 0;
  double width = 0;
  double height = 0;
};

class Workspace {
 public:
  Workspace(Workspace&&) = default;
  Workspace& operator=(Workspace&&) = default;

  std::optional<bool> GetBrowserPreference(BrowserPreference key) const {
    int32_t value = 0;
    if (aven_core_workspace_get_browser_preference(
            handle_.get(), static_cast<int32_t>(key), &value) !=
        AVEN_WORKSPACE_OK) {
      return std::nullopt;
    }
    return value != 0;
  }

  WorkspaceResult SetBrowserPreference(BrowserPreference key, bool value) {
    char* message = nullptr;
    const auto status = aven_core_workspace_set_browser_preference(
        handle_.get(), static_cast<int32_t>(key), value, &message);
    return {{}, TakeString(message), static_cast<WorkspaceStatus>(status)};
  }

  std::optional<PrimaryWindowFrame> GetPrimaryWindowFrame(
      decltype(&aven_core_workspace_get_primary_window_placement) get) const {
    PrimaryWindowFrame frame;
    if (!get || get(handle_.get(), &frame.x, &frame.y, &frame.width,
                    &frame.height) != AVEN_WORKSPACE_OK) {
      return std::nullopt;
    }
    return frame;
  }

  WorkspaceResult SetPrimaryWindowFrame(
      decltype(&aven_core_workspace_set_primary_window_placement) set,
      const PrimaryWindowFrame& frame) {
    if (!set)
      return {{}, {}, WorkspaceStatus::kUnsupported};
    char* error = nullptr;
    const auto status =
        set(handle_.get(), frame.x, frame.y, frame.width, frame.height, &error);
    return {{}, TakeString(error), static_cast<WorkspaceStatus>(status)};
  }

  std::string PinnedReturnURL(
      decltype(&aven_core_workspace_pinned_return_url) get,
      const std::string& space,
      const std::string& tab) const {
    return TakeString(get(handle_.get(), space.c_str(), tab.c_str()));
  }

  WorkspaceResult ReorderOrdinaryTab(
      decltype(&aven_core_workspace_reorder_ordinary_tab) reorder,
      const char* space,
      const char* tab,
      const char* anchor,
      bool after) {
    char* error = nullptr;
    const auto status =
        reorder(handle_.get(), space, tab, anchor, after, &error);
    return {{}, TakeString(error), static_cast<WorkspaceStatus>(status)};
  }

  std::vector<WebsiteProfileRule> website_profiles() const {
    std::vector<WebsiteProfileRule> rules;
    aven_core_workspace_visit_website_profiles(
        handle_.get(), &rules,
        [](void* context, const char* host, const char* profile_id) {
          static_cast<std::vector<WebsiteProfileRule>*>(context)->push_back(
              {host, profile_id});
        });
    return rules;
  }

  bool CanAssignWebsiteProfile(std::string_view input,
                               std::string_view profile_id) const {
    return !HasEmbeddedNull({input, profile_id}) &&
           aven_core_workspace_can_assign_website_profile(
               handle_.get(), std::string(input).c_str(),
               std::string(profile_id).c_str()) != 0;
  }

  WorkspaceResult SetWebsiteProfile(
      std::string_view input,
      std::optional<std::string_view> profile_id = std::nullopt) {
    if (HasEmbeddedNull({input, profile_id.value_or("")}))
      return {{}, "Invalid website profile input.", WorkspaceStatus::kInvalid};
    const std::string profile(profile_id.value_or(""));
    char* message = nullptr;
    const auto status = aven_core_workspace_set_website_profile(
        handle_.get(), std::string(input).c_str(),
        profile_id ? profile.c_str() : nullptr, &message);
    return {{}, TakeString(message), static_cast<WorkspaceStatus>(status)};
  }

  static std::optional<Workspace> Open(const std::filesystem::path& path,
                                       std::string& error) {
    const auto encoded = path.u8string();
    char* message = nullptr;
    int32_t status = AVEN_WORKSPACE_INVALID;
    auto handle = aven_core_workspace_open(
        reinterpret_cast<const char*>(encoded.c_str()), &status, &message);
    error = TakeString(message);
    if (!handle)
      return std::nullopt;
    return Workspace(handle);
  }

  RegularWindow NewRegularWindow(const RegularWindow* source = nullptr) {
    return RegularWindow(aven_core_regular_window_open(
        handle_.get(), source ? source->handle_.get() : nullptr));
  }

  PrivateWindow NewPrivateWindow(const RegularWindow* source = nullptr) {
    return PrivateWindow(aven_core_private_window_open(
        handle_.get(), source ? source->handle_.get() : nullptr, nullptr,
        nullptr));
  }

  std::optional<Glance> NewGlance(const RegularWindow* source,
                                  std::string_view profile,
                                  std::string_view generation) {
    if ((source && !*source) || HasEmbeddedNull({profile, generation}))
      return std::nullopt;
    auto id = TakeString(aven_core_workspace_begin_glance(
        handle_.get(), source ? source->handle_.get() : nullptr,
        std::string(profile).c_str(), std::string(generation).c_str()));
    if (id.empty())
      return std::nullopt;
    return Glance(handle_, std::move(id), profile, generation);
  }

  std::vector<WorkspaceRow> rows() const {
    std::vector<WorkspaceRow> rows;
    aven_core_workspace_visit(handle_.get(), &rows,
                              internal::VisitWorkspaceRow);
    return rows;
  }

  std::vector<ArchiveRow> archive_rows(std::string_view query = {},
                                       std::string_view profile_id = {}) const {
    std::vector<ArchiveRow> rows;
    if (HasEmbeddedNull({query, profile_id}))
      return rows;
    aven_core_workspace_visit_archive(
        handle_.get(), std::string(query).c_str(),
        std::string(profile_id).c_str(), &rows,
        [](void* context, const char* id, const char* title, const char* host,
           const char* profile_id, double closed_at, int32_t restorable) {
          static_cast<std::vector<ArchiveRow>*>(context)->push_back(
              {id, title, host, profile_id, closed_at, restorable != 0});
        });
    return rows;
  }

  ArchiveRestorePlan PrepareArchiveRestore(std::string_view archive_id) const {
    if (HasEmbeddedNull({archive_id}))
      return {{}, {}, WorkspaceStatus::kInvalid};
    char* profile_id = nullptr;
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* url = aven_core_workspace_prepare_archive_restore(
        handle_.get(), std::string(archive_id).c_str(), &profile_id, &status);
    return {TakeString(profile_id), TakeString(url),
            static_cast<WorkspaceStatus>(status)};
  }

  WorkspaceResult RestoreArchivedTab(std::string_view archive_id,
                                     std::string_view ready_profile_id) {
    if (HasEmbeddedNull({archive_id, ready_profile_id}))
      return {{}, "Invalid workspace input.", WorkspaceStatus::kInvalid};
    char* message = nullptr;
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* result = aven_core_workspace_restore_archived_tab(
        handle_.get(), std::string(archive_id).c_str(),
        std::string(ready_profile_id).c_str(), &status, &message);
    return {TakeString(result), TakeString(message),
            static_cast<WorkspaceStatus>(status)};
  }

  std::vector<SplitGroup> split_groups() const {
    std::vector<SplitGroup> groups;
    aven_core_workspace_visit_splits(handle_.get(), &groups,
                                     internal::VisitSplitPane);
    return groups;
  }

  WorkspaceResult Apply(WorkspaceAction action,
                        std::string_view id = {},
                        std::string_view value = {},
                        std::string_view argument = {}) {
    if (id.find('\0') != id.npos || value.find('\0') != value.npos ||
        argument.find('\0') != argument.npos) {
      return {{}, "Invalid workspace input.", WorkspaceStatus::kInvalid};
    }
    char* message = nullptr;
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* result = aven_core_workspace_apply(
        handle_.get(), static_cast<int32_t>(action), std::string(id).c_str(),
        std::string(value).c_str(), std::string(argument).c_str(), &status,
        &message);
    return {TakeString(result), TakeString(message),
            static_cast<WorkspaceStatus>(status)};
  }

  NavigationProfileDecision CheckNavigationProfile(
      std::string_view url,
      std::string_view context_profile_id,
      std::string_view tab_id = {}) const {
    if (url.find('\0') != url.npos ||
        context_profile_id.find('\0') != context_profile_id.npos ||
        tab_id.find('\0') != tab_id.npos) {
      return NavigationProfileDecision::kInvalid;
    }
    return static_cast<NavigationProfileDecision>(
        aven_core_workspace_check_navigation_profile(
            handle_.get(), std::string(url).c_str(),
            std::string(context_profile_id).c_str(),
            std::string(tab_id).c_str()));
  }

  LinkPresentationDecision ResolveLinkPresentation(
      std::string_view url,
      std::string_view source_tab_uuid,
      std::string_view context_profile_uuid,
      uint32_t flags) const {
    if (url.find('\0') != url.npos ||
        source_tab_uuid.find('\0') != source_tab_uuid.npos ||
        context_profile_uuid.find('\0') != context_profile_uuid.npos) {
      return LinkPresentationDecision::kNone;
    }
    return static_cast<LinkPresentationDecision>(
        aven_core_workspace_resolve_link_presentation(
            handle_.get(), std::string(url).c_str(),
            std::string(source_tab_uuid).c_str(),
            std::string(context_profile_uuid).c_str(), flags));
  }

  std::string BeginQuickView(std::string_view url,
                             std::string_view source_tab_id,
                             std::string_view actual_profile_id,
                             uint32_t flags,
                             std::string_view page_instance_id) {
    if (HasEmbeddedNull(
            {url, source_tab_id, actual_profile_id, page_instance_id})) {
      return {};
    }
    return TakeString(aven_core_workspace_begin_quick_view(
        handle_.get(), std::string(url).c_str(),
        std::string(source_tab_id).c_str(),
        std::string(actual_profile_id).c_str(), flags,
        std::string(page_instance_id).c_str()));
  }

  std::string RequestQuickViewClose(std::string_view preview_id,
                                    std::string_view page_instance_id) {
    if (HasEmbeddedNull({preview_id, page_instance_id}))
      return {};
    return TakeString(aven_core_workspace_request_quick_view_close(
        handle_.get(), std::string(preview_id).c_str(),
        std::string(page_instance_id).c_str()));
  }

  bool FinishQuickViewClose(std::string_view preview_id,
                            std::string_view page_instance_id,
                            std::string_view token,
                            bool closed) {
    if (HasEmbeddedNull({preview_id, page_instance_id, token}))
      return false;
    return aven_core_workspace_finish_quick_view_close(
               handle_.get(), std::string(preview_id).c_str(),
               std::string(page_instance_id).c_str(),
               std::string(token).c_str(), closed) != 0;
  }

  bool DiscardQuickView(std::string_view preview_id,
                        std::string_view page_instance_id) {
    if (HasEmbeddedNull({preview_id, page_instance_id}))
      return false;
    return aven_core_workspace_discard_quick_view(
               handle_.get(), std::string(preview_id).c_str(),
               std::string(page_instance_id).c_str()) != 0;
  }

  WorkspaceResult PromoteQuickView(std::string_view preview_id,
                                   std::string_view page_instance_id,
                                   std::string_view actual_profile_id,
                                   std::string_view committed_url,
                                   std::string_view title) {
    if (HasEmbeddedNull({preview_id, page_instance_id, actual_profile_id,
                         committed_url, title})) {
      return {{}, "Invalid workspace input.", WorkspaceStatus::kInvalid};
    }
    char* message = nullptr;
    int32_t status = AVEN_WORKSPACE_INVALID;
    char* result = aven_core_workspace_promote_quick_view(
        handle_.get(), std::string(preview_id).c_str(),
        std::string(page_instance_id).c_str(),
        std::string(actual_profile_id).c_str(),
        std::string(committed_url).c_str(), std::string(title).c_str(), &status,
        &message);
    return {TakeString(result), TakeString(message),
            static_cast<WorkspaceStatus>(status)};
  }

  NavigationShortcutResult ResolveNavigationShortcut(
      NavigationShortcut kind,
      int32_t ordinal = 0,
      bool closing = false) const {
    int32_t target = AVEN_SHORTCUT_TARGET_NONE;
    int32_t focus = 0;
    char* result = aven_core_workspace_resolve_navigation_shortcut(
        handle_.get(), static_cast<int32_t>(kind), ordinal, closing, &target,
        &focus);
    return {static_cast<NavigationShortcutTarget>(target), TakeString(result),
            focus != 0};
  }

  CommandBarSession NewCommandBar(bool edit_current) const {
    return CommandBarSession(
        aven_core_command_open(handle_.get(), edit_current));
  }

  RecentTabsSession NewRecentTabs(bool backward = false) const {
    return RecentTabsSession(
        aven_core_recent_tabs_open(handle_.get(), backward));
  }

  CommandBarSession NewSplitCommandBar() const {
    return CommandBarSession(aven_core_command_open_split(handle_.get()));
  }

  std::optional<SpaceStyle> GetSpaceStyle(std::string_view id) const {
    if (id.find('\0') != id.npos)
      return std::nullopt;
    std::optional<SpaceStyle> style;
    aven_core_workspace_visit_space_style(
        handle_.get(), std::string(id).c_str(), &style,
        [](void* context, const char* name, const char* symbol,
           const char* tint, int32_t appearance, double opacity, double grain,
           double effective_opacity, double effective_grain, int32_t count,
           double hue, double spread, double saturation, double second_hue,
           double third_hue) {
          *static_cast<std::optional<SpaceStyle>*>(context) = SpaceStyle{
              name,
              symbol,
              tint,
              static_cast<SpaceAppearance>(appearance),
              opacity < 0 ? std::nullopt : std::optional<double>(opacity),
              grain < 0 ? std::nullopt : std::optional<double>(grain),
              effective_opacity,
              effective_grain,
              count > 0
                  ? std::optional<SpaceGradientStyle>(SpaceGradientStyle{
                        count, hue, spread, saturation, second_hue, third_hue})
                  : std::nullopt};
        });
    return style;
  }

  WorkspaceResult EditSpace(std::string_view id, const SpaceStyle& style) {
    if (id.find('\0') != id.npos || style.name.find('\0') != style.name.npos ||
        style.symbol.find('\0') != style.symbol.npos ||
        style.tint.find('\0') != style.tint.npos) {
      return {{}, "Invalid Space style.", WorkspaceStatus::kInvalid};
    }
    const auto gradient = style.gradient.value_or(SpaceGradientStyle{});
    char* error = nullptr;
    const auto status = aven_core_workspace_edit_space(
        handle_.get(), std::string(id).c_str(), style.name.c_str(),
        style.symbol.c_str(), style.tint.c_str(),
        static_cast<int32_t>(style.appearance), style.opacity.value_or(-1),
        style.grain.value_or(-1), gradient.count, gradient.hue, gradient.spread,
        gradient.saturation, &error);
    return {{}, TakeString(error), static_cast<WorkspaceStatus>(status)};
  }

 private:
  static bool HasEmbeddedNull(std::initializer_list<std::string_view> values) {
    for (const auto value : values) {
      if (value.find('\0') != value.npos)
        return true;
    }
    return false;
  }

  explicit Workspace(AvenCoreWorkspaceHandle handle)
      : handle_(handle, aven_core_workspace_close) {}

  static std::string TakeString(char* value) {
    return CommandBarSession::TakeString(value);
  }

  std::shared_ptr<void> handle_;
};

}  // namespace aven::desktop

#endif  // AVEN_DESKTOP_PROTOTYPE_WORKSPACE_H_
