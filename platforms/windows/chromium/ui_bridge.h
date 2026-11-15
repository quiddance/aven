#ifndef AVEN_DESKTOP_UI_BRIDGE_H_
#define AVEN_DESKTOP_UI_BRIDGE_H_

#include <stddef.h>
#include <stdint.h>

#include <windows.h>

// WinUI borrows these pointers across a fixed C++ DLL interface.
#if defined(AVEN_DESKTOP)
#include "base/memory/raw_ptr_exclusion.h"
#define AVEN_UI_BORROWED RAW_PTR_EXCLUSION
#else
#define AVEN_UI_BORROWED
#endif

namespace aven {

enum class Action {
  kNewTab,
  kLocation,
  kSelect,
  kClose,
  kBack,
  kForward,
  kReload,
  kDevTools,
  // A nonzero argument transfers focus to another native surface.
  kDismiss,
  kCloseWindow,
  kToggleSidebar,
  kNavigateSidebar,
  kFind,
  kEndCommandSession
};

enum class SidebarRowKind {
  kSidebar,
  kProfile,
  kSpace,
  kEssential,
  kPin,
  kFolder,
  kFolderTab,
  kDivider,
  kNewTab,
  kRegular,
  kSplit
};

enum class WorkspaceCommand {
  kAddProfile,
  kAddSpace,
  kSelectSpace,
  kSelectTab,
  kCloseTab,
  kAddFolder,
  kToggleFolder,
  kTogglePins,
  kPinTab,
  kUnpinTab,
  kMakeEssential,
  kMoveTabToFolder,
  kRenameTab,
  kSetSidebarVisible,
  kSetSidebarPosition,
  kReturnToPinnedURL,
  kAddTabToSplit,
  kDetachSplitPane,
  kSetSplitLayout,
  kDissolveSplit,
  kShowTabInWindow
};

struct SplitPaneDisplay {
  const char* id;
  const wchar_t* title;
  bool selected;
};

struct SidebarRowDisplay {
  SidebarRowKind kind;
  const char* id;
  const wchar_t* title;
  const wchar_t* icon;
  bool selected;
  bool collapsed;
  bool pinned;
  const char* profile_id = "";
  const char* split_id = nullptr;
  AVEN_UI_BORROWED const SplitPaneDisplay* split_panes = nullptr;
  size_t split_pane_count = 0;
  bool can_add_to_split = false;
};

enum class CommandRowKind {
  kProvider,
  kNavigation,
  kOpenTab,
  kClosedTab,
  kHistory
};
enum class CommandResult { kNone, kProvider, kDismiss };
enum class DownloadAction { kPause, kResume, kCancel };

struct DownloadDisplay {
  uint64_t transfer_id;
  const wchar_t* name;
  const wchar_t* status;
  double progress;
  bool running;
  bool can_pause;
  bool can_resume;
  bool can_cancel;
};
enum class SpaceAppearance { kAutomatic, kLight, kDark };
enum class SidebarNavigation {
  kNextTab,
  kPreviousTab,
  kLastTab,
  kNumberedTab,
  kNextSpace,
  kPreviousSpace,
  kNumberedSpace,
};

constexpr size_t SidebarNavigationArgument(SidebarNavigation key,
                                           int ordinal = 0) {
  return (static_cast<size_t>(key) << 4) | static_cast<size_t>(ordinal);
}

struct SpaceStyleDisplay {
  const char* id;
  const wchar_t* name;
  const wchar_t* symbol;
  const wchar_t* tint;
  SpaceAppearance appearance;
  double opacity;
  double effective_opacity;
  int gradient_count;
  double hue;
  double spread;
  double saturation;
  double second_hue;
  double third_hue;
};

struct CommandRowDisplay {
  CommandRowKind kind;
  const wchar_t* title;
  const wchar_t* detail;
  const wchar_t* action;
  bool selected;
  bool enabled;
};

using CommandResults = void (*)(void*,
                                const CommandRowDisplay*,
                                size_t,
                                const wchar_t* provider);

struct UiCallbacks {
  AVEN_UI_BORROWED void* context;
  void (*action)(void*, Action, size_t);
  const wchar_t* (*resolve)(void*, const wchar_t*, bool*);
  void (*submit)(void*);
  void (*layout)(void*, int, int, int, int, bool);
  void (*closed)(void*);
  void (*clip_page)(void*, double leading_dip, double trailing_dip) = nullptr;
  void (*workspace_action)(void*,
                           WorkspaceCommand,
                           const char*,
                           const wchar_t*) = nullptr;
  void (*command_results)(void*,
                          const wchar_t*,
                          int move,
                          bool clear_provider,
                          void*,
                          CommandResults) = nullptr;
  CommandResult (*command_submit)(void*,
                                  size_t index,
                                  bool use_index,
                                  bool provider_only) = nullptr;
  bool (*edit_space_style)(void*, const SpaceStyleDisplay&) = nullptr;
  void (*find)(void*, const wchar_t* query, bool forward, bool next) = nullptr;
  void (*dismiss_find)(void*) = nullptr;
  void (*download_action)(void*,
                          DownloadAction,
                          uint64_t transfer_id) = nullptr;
};
struct TabDisplay {
  const wchar_t* title;
  bool selected;
  uintptr_t id = 0;
};
struct TabSplitDisplay {
  size_t anchor;
  AVEN_UI_BORROWED const size_t* panes;
  size_t pane_count;
};
struct UiApi {
  HWND (*open)(UiCallbacks);
  void (*destroy)();
  void (*update)(const TabDisplay*,
                 size_t,
                 const wchar_t*,
                 bool,
                 bool,
                 bool,
                 bool);
  void (*command_bar)(bool, const wchar_t*);
  void (*close)();
  void (*toggle_sidebar)();
  void (*confirm_unload)(bool is_reload,
                         void* context,
                         void (*resolved)(void*, bool));
  void (*cancel_unload)();
  void (*workspace)(const SidebarRowDisplay*, size_t count);
  void (*space_style)(const SpaceStyleDisplay&);
  void (*workspace_status)(const wchar_t*);
  bool (*show_find)(bool focus);
  void (*hide_find)();
  void (*find_result)(int total, int active);
  void (*downloads)(const DownloadDisplay*,
                    size_t count,
                    size_t active,
                    double overall_progress);
  void (*split_ring)(double x,
                     double y,
                     double width,
                     double height,
                     bool visible);
};

using GetUiApi = const UiApi* (*)();
inline constexpr char kGetUiApiSymbol[] = "AvenGetUiApi10";

using ConfirmUnloadWithPage = void (*)(HWND owner,
                                       bool is_reload,
                                       const wchar_t* page_origin,
                                       void* context,
                                       void (*resolved)(void*, bool));
inline constexpr char kConfirmUnloadWithPageSymbol[] =
    "AvenConfirmUnloadWithPage1";

// Opaque identifiers are scoped to AvenRunApplication's UI thread. A retired
// identifier never selects a later window. Callers own callback contexts until
// retire succeeds or the application run ends.
using RegularWindowHandle = uint64_t;

struct RegularWindowApi {
  RegularWindowHandle (*create)(UiCallbacks);
  HWND (*get_hwnd)(RegularWindowHandle);
  // Strings and tab rows are borrowed for the call.
  bool (*update)(RegularWindowHandle,
                 const TabDisplay*,
                 size_t count,
                 const wchar_t* address,
                 bool back,
                 bool forward,
                 bool loading,
                 bool has_page);
  // Queue an approved close. A native close gesture instead emits kCloseWindow
  // to the specific callback context and awaits the host's decision.
  bool (*request_close)(RegularWindowHandle);
  // Succeeds only after the window's closed callback returns.
  bool (*retire)(RegularWindowHandle);
  bool (*quit_if_idle)();
};

using GetRegularWindowApi = const RegularWindowApi* (*)();
inline constexpr char kGetRegularWindowApiSymbol[] = "AvenGetRegularWindowApi1";

using RefreshCommandResults = void (*)();
inline constexpr char kRefreshCommandResultsSymbol[] =
    "AvenRefreshCommandResults";
using SplitTabAction = void (*)(void*, Action, uintptr_t);
// Rows and pane indices are borrowed for the call. Only the select/close
// callback and its context remain in use until the WinUI window is destroyed.
using UpdateSplitTabs = void (*)(const TabDisplay*,
                                 size_t,
                                 const TabSplitDisplay*,
                                 size_t,
                                 void*,
                                 SplitTabAction);
inline constexpr char kUpdateSplitTabsSymbol[] = "AvenUpdateSplitTabs";
using SplitCommandPreview = void (*)(bool, double, double, double, double);
inline constexpr char kSplitCommandPreviewSymbol[] = "AvenSplitCommandPreview";

struct QuickViewApi {
  HWND (*open)(void*, void (*)(void*), const RECT*);
  void (*position)(const RECT*);
  void (*origin)(const wchar_t*);
  void (*prompt)(bool);
  void (*close)();
};
using GetQuickViewApi = const QuickViewApi* (*)();
inline constexpr char kGetQuickViewApiSymbol[] = "AvenGetQuickViewApi";

struct QuickViewRailApi {
  HWND (*open)(void*, void (*)(void*), const RECT*);
  bool (*viewport)(HWND, RECT*);
};
using GetQuickViewRailApi = const QuickViewRailApi* (*)();
inline constexpr char kGetQuickViewRailApiSymbol[] = "AvenGetQuickViewRailApi1";

struct QuickViewPromotionApi {
  void (*bind)(void*, void (*)(void*));
  void (*update)(bool enabled, const wchar_t* error);
};
using GetQuickViewPromotionApi = const QuickViewPromotionApi* (*)();
inline constexpr char kGetQuickViewPromotionApiSymbol[] =
    "AvenGetQuickViewPromotionApi";

enum class RecentTabsAction {
  kForward,
  kBackward,
  kCommit,
  kCancel,
  kChoose,
  kClose
};
using RecentTabsActionCallback = void (*)(void*, RecentTabsAction, const char*);
struct RecentTabDisplay {
  const char* id;
  const wchar_t* title;
  const wchar_t* space;
  bool highlighted;
};
struct RecentTabsApi {
  void (*bind)(void*, RecentTabsActionCallback);
  bool (*open)();
  void (*update)(const RecentTabDisplay*, size_t);
  void (*close)();
};
using GetRecentTabsApi = const RecentTabsApi* (*)();
inline constexpr char kGetRecentTabsApiSymbol[] = "AvenGetRecentTabsApi";

enum class Setting { kSidebarRight, kShowFullURL, kQuickViewShiftClick };
struct SettingsValues {
  bool sidebar_right;
  bool show_full_url;
  bool quick_view_shift_click;
};
struct SettingsApi {
  void (*bind)(void*, void (*)(void*));
  bool (*open)(SettingsValues,
               void*,
               bool (*)(void*, Setting, bool),
               void (*)(void*));
  void (*update)(SettingsValues);
};
using GetSettingsApi = const SettingsApi* (*)();
inline constexpr char kGetSettingsApiSymbol[] = "AvenGetSettingsApi";

struct WebsiteProfileOption {
  const char* id;
  const wchar_t* name;
};
struct WebsiteProfileRuleDisplay {
  const wchar_t* host;
  const char* profile_id;
};
using WebsiteProfileSnapshot = void (*)(void* sink,
                                        const WebsiteProfileOption*,
                                        size_t,
                                        const WebsiteProfileRuleDisplay*,
                                        size_t,
                                        const char* active_profile);
struct WebsiteProfileSettingsCallbacks {
  AVEN_UI_BORROWED void* context;
  // All strings and rows are borrowed for the synchronous callback only.
  void (*read)(void*, void*, WebsiteProfileSnapshot);
  bool (*can_assign)(void*, const wchar_t*, const char* profile_id);
  // A null profile removes the exact host. On failure the sink receives an
  // optional borrowed message before the call returns.
  bool (*set)(void*,
              const wchar_t*,
              const char* profile_id,
              void*,
              void (*error)(void*, const wchar_t*));
};
using BindWebsiteProfileSettings = void (*)(WebsiteProfileSettingsCallbacks);
inline constexpr char kBindWebsiteProfileSettingsSymbol[] =
    "AvenBindWebsiteProfileSettings1";

enum class ArchiveAction { kOpen, kClose, kSearch, kRestore };
using ArchiveActionCallback = void (*)(void*, ArchiveAction, const wchar_t*);
struct ArchiveRowDisplay {
  const wchar_t* id;
  const wchar_t* title;
  const wchar_t* origin;
  const wchar_t* date;
  bool enabled;
};
struct ArchiveApi {
  void (*bind)(void*, ArchiveActionCallback);
  bool (*open)();
  void (*close)();
  void (*update)(const ArchiveRowDisplay*, size_t, const wchar_t*, bool);
};
using GetArchiveApi = const ArchiveApi* (*)();
inline constexpr char kGetArchiveApiSymbol[] = "AvenGetArchiveApi";

struct ReopenArchiveApi {
  void (*bind)(void* context, void (*reopen)(void*), bool (*available)(void*));
  bool (*can_reopen)();
  void (*status)(const wchar_t*);
};
using GetReopenArchiveApi = const ReopenArchiveApi* (*)();
inline constexpr char kGetReopenArchiveApiSymbol[] = "AvenGetReopenArchiveApi1";

struct PrimaryIslandApi {
  using Opened = void (*)(void* context, HWND owner);
  // The App and its dispatcher already exist. The callback completes on that
  // dispatcher with the same main-window HWND used by the legacy UI API.
  bool (*open)(UiCallbacks, void* context, Opened);
  // Windows are borrowed for this call and must be visible, direct children of
  // the exact owner on the same UI thread.
  bool (*present_pages)(HWND owner, const HWND* windows, size_t count);
};
using GetPrimaryIslandApi = const PrimaryIslandApi* (*)();
inline constexpr char kGetPrimaryIslandApiSymbol[] = "AvenGetPrimaryIslandApi1";

}  // namespace aven

#undef AVEN_UI_BORROWED

#endif  // AVEN_DESKTOP_UI_BRIDGE_H_
