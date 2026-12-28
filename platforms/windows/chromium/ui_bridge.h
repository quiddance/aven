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
  // Argument 1 transfers focus to another native surface.
  kDismiss,
  kCloseWindow,
  kToggleSidebar,
  kNavigateSidebar,
  kFind,
  kEndCommandSession
};

// Regular callbacks keep argument zero as the legacy Reload/Stop button.
// Private callbacks have their own independently scoped argument protocol.
inline constexpr size_t kRegularExplicitReloadArgument = 1;

// A focused primary sidebar toggle returns input to the mounted renderer.
inline constexpr size_t kRegularSidebarFocusArgument = 2;

// Optional presentation hint for the existing regular/private page update.
// A zero generation denotes the regular window identified by owner/context.
// The controller still checks the selected page when the command runs.
using SetPageReloadEligibility = bool (*)(HWND owner,
                                          void* context,
                                          uint64_t private_generation,
                                          bool enabled);
inline constexpr char kSetPageReloadEligibilitySymbol[] =
    "AvenSetPageReloadEligibility1";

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
enum class CommandResult { kNone, kProvider, kDismiss, kBrowse };
enum class DownloadAction {
  kPause,
  kResume,
  kCancel,
  kOpen,
  kInspect,
  kVerify,
  kDrag
};

// Optional companion to DownloadDisplay. The UI owns a fresh ticket for each
// visible file. Native borrows it synchronously before each asynchronous read.
// Neither a filesystem path nor authority to open one crosses this boundary.
struct RecentDownload {
  uint64_t token;
  double started;
  AVEN_UI_BORROWED const char* host;
  bool openable;
  bool image;
};
struct RecentDownloads {
  enum class Event {
    kSnapshot,
    kTicket,
    kInspect,
    kVerify,
    kMissing,
    kUnavailable,
    kDragTicket,
    kStartDrag,
    kDragging,
    kEndDrag
  };
  Event event = Event::kSnapshot;
  AVEN_UI_BORROWED const RecentDownload* rows = nullptr;
  size_t count = 0;
  bool all_paused = false;
  uint64_t token = 0;
  uint64_t ticket = 0;
  AVEN_UI_BORROWED const char* identity = nullptr;
  AVEN_UI_BORROWED void* stream = nullptr;  // Borrowed IStream.
};
using UpdateRecentDownloads = uint64_t (*)(HWND,
                                           uint64_t,
                                           const RecentDownloads*);
inline constexpr char kUpdateRecentDownloadsSymbol[] =
    "AvenUpdateRecentDownloads1";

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
// An optional, owner-local visual event. Only client coordinates cross the
// boundary. Restoring or refreshing transfer rows never sends this event.
using WindowDownloadStarted = void (*)(HWND owner,
                                       uint64_t private_generation,
                                       POINT origin);
inline constexpr char kWindowDownloadStartedSymbol[] =
    "AvenWindowDownloadStarted1";

// Optional extension; the existing DownloadDisplay layout remains unchanged.
using UpdateDownloadOpenability = void (*)(HWND,
                                           uint64_t,
                                           const uint64_t*,
                                           size_t);
inline constexpr char kUpdateDownloadOpenabilitySymbol[] =
    "AvenUpdateDownloadOpenability1";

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
  double grain = -1;
  double effective_grain = 0;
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

// For a null command query, pause during IME preedit instead of committing
// an empty draft. The move argument otherwise has no meaning without rows.
inline constexpr int kPauseEmptySearch = 1;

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
  // Pinned regular windows only. A null query pauses or clears empty-page
  // search and returns just the provider name. L"" is an ordinary lookup.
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
inline constexpr char kGetUiApiSymbol[] = "AvenGetUiApi11";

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

// Optional pinned presentation. Context is this regular owner's registered
// UiCallbacks context. Each successful open has a process-lifetime generation.
struct PinnedQuickViewKey {
  HWND owner = nullptr;
  HWND window = nullptr;
  uint64_t generation = 0;
};
struct PinnedQuickViewCallbacks {
  void (*request_close)(void*, PinnedQuickViewKey);
  void (*request_promote)(void*, PinnedQuickViewKey);
};
struct PinnedQuickViewDisplay {
  const wchar_t* origin;
  const wchar_t* error;
  bool can_promote;
};
struct PinnedQuickViewApi {
  PinnedQuickViewKey (*open)(HWND owner,
                             void* context,
                             PinnedQuickViewCallbacks,
                             const RECT* source);
  // Source uses owner-client physical pixels; viewport uses shell-client
  // physical pixels. Borrowed values are synchronous. Failure keeps outputs.
  bool (*layout)(void*, PinnedQuickViewKey, const RECT* source, RECT* viewport);
  bool (*update)(void*, PinnedQuickViewKey, PinnedQuickViewDisplay);
  bool (*prompt)(void*, PinnedQuickViewKey, bool presented);
  // Shell retirement only. Native Chromium owns consent and page teardown.
  bool (*close)(void*, PinnedQuickViewKey);
};
using GetPinnedQuickViewApi = const PinnedQuickViewApi* (*)();
inline constexpr char kGetPinnedQuickViewApiSymbol[] =
    "AvenGetPinnedQuickViewApi1";

// Optional motion companion; the original presentation table stays unchanged.
// Origin is borrowed owner-client physical pixels, or null for its center.
struct PinnedQuickViewMotionFrame {
  double progress;
  bool spatial;
  bool revealed;
  bool interactive;
};
struct PinnedQuickViewMotionApi {
  PinnedQuickViewKey (*open)(HWND,
                             void*,
                             PinnedQuickViewCallbacks,
                             const RECT*,
                             const POINT* origin);
  bool (*frame)(void*, PinnedQuickViewKey, PinnedQuickViewMotionFrame);
  bool (*settle)(void*, PinnedQuickViewKey);
};
using GetPinnedQuickViewMotionApi = const PinnedQuickViewMotionApi* (*)();
inline constexpr char kGetPinnedQuickViewMotionApiSymbol[] =
    "AvenGetPinnedQuickViewMotionApi1";

// Optional UI-only Glance capability. The regular HWND/context is a logical
// association, never GW_OWNER or authority to close/park/reparent that owner.
// All functions/callbacks use the same UI thread. No callback may throw.
inline constexpr uint32_t kPinnedGlanceUiVersion = 1;
struct PinnedGlanceKey {
  HWND owner = nullptr;
  HWND window = nullptr;
  uint64_t generation = 0;
  bool operator==(const PinnedGlanceKey&) const = default;
};
enum class PinnedGlanceAction : uint32_t {
  kBack,
  kForward,
  kReload,
  kRequestClose,
  kFocusPage,
  kOpenInSpace
};
struct PinnedGlanceCallbacks {
  uint32_t version;
  uint32_t size;
  AVEN_UI_BORROWED void* context;
  // Mandatory controller lease, distinct from the regular owner's context.
  // One successful retain before publication; release on failed open or after
  // exact once-only retired. Failed open publishes no key/retired callback.
  // Each native callback MUST acquire a strong registered controller reference
  // before branching and keep it through return: synchronous retire can release
  // this UI lease before the callback unwinds.
  bool (*retain)(void*);
  void (*release)(void*);
  bool (*action)(void*,
                 PinnedGlanceKey,
                 PinnedGlanceAction,
                 const char* space_id);
  bool (*navigate)(void*, PinnedGlanceKey, const wchar_t* text);
  // Glance-client physical pixels. Native owns its direct child viewport.
  void (*layout)(void*, PinnedGlanceKey, RECT viewport, bool visible);
  void (*prompt_result)(void*, PinnedGlanceKey, uint64_t prompt, bool allow);
  // Notification only: never a request to close Core or Chromium again.
  void (*retired)(void*, PinnedGlanceKey);
};
struct PinnedGlanceTarget {
  const char* id;
  const wchar_t* name;
  bool enabled;
};
struct PinnedGlanceDisplay {
  uint32_t version;
  uint32_t size;
  const wchar_t* profile;
  const wchar_t* address;
  const wchar_t* committed;
  const wchar_t* status;
  const wchar_t* address_shortcut;
  const wchar_t* promote_shortcut;
  const wchar_t* reload_shortcut;
  const wchar_t* close_shortcut;
  const char* selected_space;
  AVEN_UI_BORROWED const PinnedGlanceTarget* targets;
  size_t target_count;
  bool insecure;
  bool page_ready;
  bool can_back;
  bool can_forward;
  bool can_reload;
  bool can_edit;
  bool can_promote;
  bool busy;
};
struct PinnedGlanceUiApi {
  // Require this exact version/size and every function before binding it.
  uint32_t version;
  uint32_t size;
  // Native supplies capability availability and resolved shortcut text. This
  // binds the exact registered primary/full-child menu, never an accelerator.
  bool (*bind)(HWND owner,
               void* owner_context,
               void (*open)(void*),
               bool enabled,
               const wchar_t* shortcut);
  // Strings/targets are borrowed for the call and copied. Multiple keys may
  // share an owner; Core/native, not UI, owns the one-Glance pilot policy.
  // Page/action/layout/prompt/retired callbacks begin after open returns and
  // publication. Lease retain/release may run synchronously during open.
  // Initial editing intent is explicit native input, never inferred by UI or
  // applied by update. Blank entry uses true; ready populated entry uses false.
  PinnedGlanceKey (*open)(HWND owner,
                          void* owner_context,
                          PinnedGlanceCallbacks,
                          const PinnedGlanceDisplay*,
                          bool initial_editing,
                          bool request_focus);
  bool (*update)(void* controller, PinnedGlanceKey, const PinnedGlanceDisplay*);
  bool (*viewport)(void* controller, PinnedGlanceKey, RECT*);
  bool (*edit)(void* controller, PinnedGlanceKey);
  bool (*focus)(void* controller, PinnedGlanceKey);
  bool (*prompt)(void* controller,
                 PinnedGlanceKey,
                 uint64_t prompt,
                 bool reload);
  // Native MUST detach its child viewport first. Approved UI retirement is
  // distinct from a user request, consumes key/prompt before callbacks, and
  // never focuses or changes a regular owner or another Glance.
  bool (*retire)(void* controller, PinnedGlanceKey);
};
using GetPinnedGlanceUiApi = const PinnedGlanceUiApi* (*)();
inline constexpr char kGetPinnedGlanceUiApiSymbol[] =
    "AvenGetPinnedGlanceUiApi1";

enum class RecentTabsAction {
  kForward,
  kBackward,
  kCommit,
  kCancel,
  kChoose,
  kClose,
  kCloseLive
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

// Optional pinned owner API; the existing singleton RecentTabsApi stays exact.
struct PinnedRecentTabsKey {
  HWND owner = nullptr;
  uint64_t generation = 0;
  bool operator==(const PinnedRecentTabsKey&) const = default;
};
using PinnedRecentTabsActionCallback = void (*)(void*,
                                                PinnedRecentTabsKey,
                                                RecentTabsAction,
                                                const char*);
using PinnedRecentTabsFocusCallback = bool (*)(void*, PinnedRecentTabsKey);
struct PinnedRecentTabsApi {
  bool (*can_open)(HWND, void*);
  PinnedRecentTabsKey (*open)(HWND, void*, PinnedRecentTabsActionCallback);
  bool (*update)(void*, PinnedRecentTabsKey, const RecentTabDisplay*, size_t);
  // Optional focus context/callback are synchronous and never retained.
  bool (*close)(void*,
                PinnedRecentTabsKey,
                void*,
                PinnedRecentTabsFocusCallback);
};
using GetPinnedRecentTabsApi = const PinnedRecentTabsApi* (*)();
inline constexpr char kGetPinnedRecentTabsApiSymbol[] =
    "AvenGetPinnedRecentTabsApi1";

enum class Setting { kSidebarRight, kShowFullURL, kQuickViewShiftClick };
struct SettingsValues {
  bool sidebar_right;
  bool show_full_url;
  bool quick_view_shift_click;
};
enum class NativeDownloadAvailability : uint32_t {
  kLoading,
  kReady,
  kUnavailable,
};

struct NativeDownloadSettingsDisplay {
  uint64_t revision;
  NativeDownloadAvailability availability;
  bool location_controlled;
  bool prompt_controlled;
  bool can_choose_folder;
  bool can_set_ask;
  bool operation_pending;
  bool ask_download_location;
  const wchar_t* folder_name;
  const wchar_t* path;
  const wchar_t* status;
  const wchar_t* error;
};

// One parent-owned profile picker; no second selection store/profile list.
// False read invokes no sink. True invokes exactly one copying sink after all
// Core visits finish. Consumers clear stale projection on false.
using NativeDownloadSettingsSnapshot =
    void (*)(void* sink,
             const char* selected_profile,
             const NativeDownloadSettingsDisplay&);

struct NativeDownloadSettingsCallbacks {
  // Settings HWND is the existing registered instance, not the browser owner.
  // Context resolves only its exact regular owner. Null initially selects that
  // owner's active Space profile; stale explicit profiles refuse, never fall
  // back. Read is valid in the background and never opens/activates a window.
  bool (*read)(void* context,
               HWND settings,
               const char* requested_profile,
               void* sink,
               NativeDownloadSettingsSnapshot);

  // Foreground-qualified user action; exact selected profile/native revision.
  // True requires admitted write and matching fresh effective readback at
  // return; all outcomes reread actual state, with no claimed disk
  // commit/rollback. Friendly synchronous errors are copied before this call
  // returns.
  bool (*set_ask)(void* context,
                  HWND settings,
                  const char* profile,
                  uint64_t expected_revision,
                  bool value,
                  void* sink,
                  void (*error)(void*, const wchar_t*));

  // Host owns the native single-folder dialog, validation and native write.
  // True means admitted/queued only. It retains no borrowed sink/strings.
  // Capture exact Settings presentation/request/profile/revision before the
  // picker; revalidate after it returns. Cancel changes nothing. Async
  // completion only updates owned state and refreshes that same
  // still-registered presentation.
  bool (*choose_folder)(void* context,
                        HWND settings,
                        const char* profile,
                        uint64_t expected_revision,
                        void* sink,
                        void (*error)(void*, const wchar_t*));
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
using BindPinnedSettings = bool (*)(HWND, void*, void (*)(void*));
inline constexpr char kBindPinnedSettingsSymbol[] = "AvenBindPinnedSettings1";

// Optional pinned General controls. Existing SettingsApi remains unchanged.
inline constexpr uint32_t kPinnedSettingsSidebar = 1u << 0;
inline constexpr uint32_t kPinnedSettingsFullURL = 1u << 1;
inline constexpr uint32_t kPinnedSettingsShiftClick = 1u << 2;
inline constexpr uint32_t kPinnedSettingsKnown =
    kPinnedSettingsSidebar | kPinnedSettingsFullURL | kPinnedSettingsShiftClick;
struct PinnedSettingsApi {
  bool (*open)(HWND owner,
               void* context,
               SettingsValues,
               uint32_t supported,
               bool (*apply)(void*, Setting, bool),
               void (*closed)(void*));
  bool (*update)(HWND owner, void* context, SettingsValues);
};
using GetPinnedSettingsApi = const PinnedSettingsApi* (*)();
inline constexpr char kGetPinnedSettingsApiSymbol[] = "AvenGetPinnedSettings2";
inline constexpr char kGetPinnedSettingsWithShiftClickSymbol[] =
    "AvenGetPinnedSettings3";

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

struct SearchProviderDisplay {
  const char* id;
  const wchar_t* name;
  const wchar_t* query_url;
};
struct SearchProviderValidation {
  bool can_add;
  bool duplicate;
};
using SearchProviderSettingsSnapshot = void (*)(void* sink,
                                                const WebsiteProfileOption*,
                                                size_t profile_count,
                                                const char* selected_profile,
                                                const SearchProviderDisplay*,
                                                size_t provider_count);
// All calls are synchronous on the owner's UI thread. Read finishes Core visits
// before invoking the sink; the sink only copies its borrowed rows and strings.
struct SearchProviderSettingsCallbacks {
  // Null selects the active Space's profile; a stale explicit profile refuses.
  bool (*read)(void*,
               const char* profile_id,
               void*,
               SearchProviderSettingsSnapshot);
  bool (*validate)(void*,
                   const char* profile_id,
                   const wchar_t* name,
                   const wchar_t* query_url,
                   SearchProviderValidation*);
  bool (*add)(void*,
              const char* profile_id,
              const wchar_t* name,
              const wchar_t* query_url,
              void*,
              void (*error)(void*, const wchar_t*));
  bool (*remove)(void*,
                 const char* profile_id,
                 const char* provider_id,
                 void*,
                 void (*error)(void*, const wchar_t*));
};
struct PinnedSearchProviderSettingsApi {
  bool (*open)(HWND owner,
               void* context,
               SettingsValues,
               uint32_t supported,
               bool (*apply)(void*, Setting, bool),
               void (*closed)(void*),
               SearchProviderSettingsCallbacks);
  bool (*refresh)(HWND owner, void* context);
};
using GetPinnedSearchProviderSettingsApi =
    const PinnedSearchProviderSettingsApi* (*)();
inline constexpr char kGetPinnedSearchProviderSettingsApiSymbol[] =
    "AvenGetPinnedSearchProviderSettingsApi1";

struct NativeSearchEngineDisplay {
  const wchar_t* keyword;
  const wchar_t* name;
  bool selectable;
};
enum class NativeSearchAvailability : uint32_t {
  kLoading,
  kReady,
  kUnavailable,
};
enum class NativeSearchMirrorStatus : uint32_t {
  kSynced,
  kPending,
  kFailed,
};
struct NativeSearchSettingsDisplay {
  uint64_t revision;
  NativeSearchAvailability availability;
  bool engine_controlled;
  bool suggestions_controlled;
  bool can_set_engine;
  bool can_set_suggestions;
  bool can_open_manage;
  bool operation_pending;
  bool suggestions;
  const wchar_t* keyword;
  const wchar_t* name;
  // Plain user-facing availability/managed/operation text, or an empty string.
  const wchar_t* status;
  NativeSearchMirrorStatus mirror_status;
  const wchar_t* mirror_error;
};
using NativeSearchSettingsSnapshot =
    void (*)(void* sink,
             const WebsiteProfileOption*,
             size_t profile_count,
             const char* selected_profile,
             const NativeSearchSettingsDisplay&,
             const NativeSearchEngineDisplay*,
             size_t engine_count);
struct NativeSearchSettingsCallbacks {
  // Null profile initially means this owner's active Space profile. Explicit
  // stale IDs never fall back. True invokes the copying sink exactly once.
  // A valid profile may return Loading while existing native preparation runs.
  // Its completion uses refresh(exact HWND, context), with no UI polling or
  // activation. Pure reads remain valid in the background. Core visits end
  // before the UI sink, and neither side retains borrowed addresses.
  bool (*read)(void*,
               const char* requested_profile,
               void* sink,
               NativeSearchSettingsSnapshot);
  // All actions carry the selected profile and its native snapshot revision.
  // The host rechecks exact owner/context/thread/lifetime and foreground/user
  // admission. It owns policy, async profile/management preparation,
  // persistence and completion. True means accepted (possibly
  // operation_pending); false reports an optional friendly borrowed error
  // synchronously. The UI copies that error and rereads effective state after
  // either result. Later async completion refreshes only the exact
  // still-registered Settings presentation. A failed Workspace mirror never
  // implies Chromium rolled back. No action can activate/rebind a different
  // owner's existing Settings window.
  bool (*set_engine)(void*,
                     const char* profile,
                     uint64_t expected_revision,
                     const wchar_t* keyword,
                     void* sink,
                     void (*error)(void*, const wchar_t*));
  bool (*set_suggestions)(void*,
                          const char* profile,
                          uint64_t expected_revision,
                          bool value,
                          void* sink,
                          void (*error)(void*, const wchar_t*));
  bool (*retry_mirror)(void*,
                       const char* profile,
                       uint64_t expected_revision,
                       void* sink,
                       void (*error)(void*, const wchar_t*));
  // Fixed chrome://settings/searchEngines only, no caller-provided URL.
  bool (*open_manage)(void*,
                      const char* profile,
                      uint64_t expected_revision,
                      void* sink,
                      void (*error)(void*, const wchar_t*));
};
// Additive optional table; ordinal assignment is intentionally pending review.
// Existing Settings/Providers/Search tables and layouts remain unchanged.
struct PinnedProfileDownloadSettingsApi {
  bool (*open)(HWND owner,
               void* context,
               SettingsValues,
               uint32_t supported_controls,
               bool (*apply)(void*, Setting, bool),
               void (*closed)(void*),
               SearchProviderSettingsCallbacks,
               NativeSearchSettingsCallbacks,
               NativeDownloadSettingsCallbacks);
  bool (*refresh)(HWND owner, void* context);
  bool (*hide_for_management)(HWND owner, void* context);
};
using GetPinnedProfileDownloadSettingsApi =
    const PinnedProfileDownloadSettingsApi* (*)();
inline constexpr char kGetPinnedProfileDownloadSettingsApiSymbol[] =
    "AvenGetPinnedProfileDownloadSettingsApi1";

struct PinnedProfileSearchSettingsApi {
  // Retains @62 General args and @64 provider callbacks in ONE owned window.
  // All five native callbacks and existing four provider callbacks are needed.
  // Missing/partial capability refuses so the host can use unchanged @64/@62.
  // Reactivation requires exact owner/context/mask/callback identity. The UI
  // retains one shared profile picker and provider drafts, not a second pane
  // selection store. Initial reads happen only after mount/closed-handler.
  bool (*open)(HWND owner,
               void* context,
               SettingsValues,
               uint32_t supported,
               bool (*apply)(void*, Setting, bool),
               void (*closed)(void*),
               SearchProviderSettingsCallbacks,
               NativeSearchSettingsCallbacks);
  // Current selected profile is retained. No activation/focus or draft loss.
  // Unchanged snapshots preserve local errors and UI state. Primary and regular
  // children route through their existing exact HWND/context registry; private
  // windows have no route. Retired/wrong owners refuse without side effects.
  bool (*refresh)(HWND owner, void* context);
  // Only after a successful native management commit and final host admission.
  // Exact current registered Settings foreground, owner/context and no owned
  // confirmation are required. Hides only this retained Settings instance.
  // Does not close, rebind, unown, activate or invoke closed. Explicit user
  // reopening shows the same instance/profile pane/provider drafts. Hidden
  // retained presentation must not block ordinary browser input/focus routes.
  bool (*hide_for_management)(HWND owner, void* context);
};
using GetPinnedProfileSearchSettingsApi =
    const PinnedProfileSearchSettingsApi* (*)();
inline constexpr char kGetPinnedProfileSearchSettingsApiSymbol[] =
    "AvenGetPinnedProfileSearchSettingsApi1";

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

// Optional pinned Split binding. Query is read-only; prepare reserves only the
// clicked intent, and commit runs after its menu closes. Existing UiCallbacks
// and prototype workspace actions keep their ABI and behavior.
enum class PinnedSplitAction {
  kOpen,
  kSetLayout,
  kMoveLeft,
  kMoveRight,
  kMoveUp,
  kMoveDown,
  kRotate,
  kDetach,
  kDissolve,
  kClosePane,
  kAddPane,
  kCloseGroup,
  kDuplicatePane,
};
using QueryPinnedSplit = bool (*)(void*,
                                  HWND,
                                  const char*,
                                  uint64_t,
                                  PinnedSplitAction,
                                  const char*);
using PreparePinnedSplit = uint64_t (*)(void*,
                                        HWND,
                                        const char*,
                                        uint64_t,
                                        PinnedSplitAction,
                                        const char*);
using CommitPinnedSplit = bool (*)(void*, HWND, uint64_t);
struct PinnedSplitPaneDisplay {
  const char* id;
  // Physical client pixels in this exact owner. The UI converts once through
  // its current DPI; mixed-DPI or changed owner geometry refuses presentation.
  RECT frame;
  bool selected;
};
struct PinnedSplitApi {
  bool (*bind)(HWND owner,
               void* context,
               QueryPinnedSplit,
               PreparePinnedSplit,
               CommitPinnedSplit);
  bool (*available)(HWND owner, void* context);
  bool (*update)(HWND owner,
                 void* context,
                 const PinnedSplitPaneDisplay*,
                 size_t count);
  bool (*hover)(HWND owner, void* context, const char* pane);
  bool (*hide)(HWND owner, void* context);
};
// Independent optional drag companion; existing menu ABI remains unchanged.
using PreviewPinnedSplitDrop = uint64_t (*)(void*,
                                            HWND,
                                            const char*,
                                            uint64_t,
                                            uint64_t,
                                            POINT,
                                            bool released);
using CommitPinnedSplitDrop = bool (*)(void*, HWND, uint64_t, uint64_t);
using CancelPinnedSplitDrop = void (*)(void*, HWND, uint64_t);
struct PinnedSplitDragSourceDisplay {
  const char* key;
  const char* profile;
  uint64_t ticket;
};
using VisitPinnedSplitDragSource =
    void (*)(void*, const PinnedSplitDragSourceDisplay*);
using ReadPinnedSplitDragSource = bool (*)(void*,
                                           HWND,
                                           const char*,
                                           uint64_t,
                                           void*,
                                           VisitPinnedSplitDragSource);
// Ordered join slots append to the existing 0...6 placement protocol.
// The existing four-pane limit still rejects a join to any full group.
enum class PinnedSplitSidebarPlacement : int32_t {
  kJoinBeforeFirst = 7,
  kJoinAfterFirst = 8,
  kJoinAfterSecond = 9,
  kJoinAfterThird = 10,
  kJoinAfterFourth = 11,
};
using PreparePinnedSplitSidebarDrop = uint64_t (*)(void*,
                                                   HWND,
                                                   const char*,
                                                   uint64_t,
                                                   int32_t placement,
                                                   const char* anchor,
                                                   uint64_t anchor_ticket,
                                                   bool released);
// One private-generation binding reuses the same board/menu/drag protocol.
// These callbacks never address a regular workspace or grant profile authority.
struct PinnedSidebarTarget;
struct PrivateSplitCallbacks {
  AVEN_UI_BORROWED void* context;
  AVEN_UI_BORROWED void* owner_context;
  QueryPinnedSplit query;
  PreparePinnedSplit prepare;
  CommitPinnedSplit commit;
  PreviewPinnedSplitDrop preview;
  CommitPinnedSplitDrop drop;
  CancelPinnedSplitDrop cancel;
  ReadPinnedSplitDragSource source;
  PreparePinnedSplitSidebarDrop sidebar;
  uint64_t (
      *placement)(void*, HWND, const char*, uint64_t, int32_t, const char*);
  void (*row)(void*, HWND, const char*, uint64_t, bool close);
  void (*blocked)(void*, HWND, bool);
};
inline constexpr uint32_t kPinnedSplitDropApiVersion = 1;
struct PinnedSplitDropApi {
  uint32_t version;
  uint32_t size;
  bool (*bind)(HWND,
               void*,
               PreviewPinnedSplitDrop,
               CommitPinnedSplitDrop,
               CancelPinnedSplitDrop);
  bool (*captured)(HWND, void*, uint64_t gesture, HWND capture, bool released);
  bool (*bind_sidebar)(HWND,
                       void*,
                       ReadPinnedSplitDragSource,
                       PreparePinnedSplitSidebarDrop);
  bool (*private_bind)(HWND, uint64_t generation, PrivateSplitCallbacks);
  bool (*private_update)(HWND,
                         uint64_t generation,
                         void*,
                         const SidebarRowDisplay*,
                         size_t,
                         const PinnedSidebarTarget*,
                         size_t,
                         const PinnedSplitPaneDisplay*,
                         size_t);
  bool (*private_hover)(HWND, uint64_t generation, void*, const char*);
  bool (*private_captured)(HWND,
                           uint64_t generation,
                           void*,
                           uint64_t,
                           HWND capture,
                           bool released);
};
using GetPinnedSplitDropApi = const PinnedSplitDropApi* (*)();
inline constexpr char kGetPinnedSplitDropApiSymbol[] =
    "AvenGetPinnedSplitDropApi1";

using GetPinnedSplitApi = const PinnedSplitApi* (*)();
inline constexpr char kGetPinnedSplitApiSymbol[] = "AvenGetPinnedSplitApi1";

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
