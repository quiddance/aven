#ifndef AVEN_WINDOWS_CHROMIUM_PAGE_ACTIONS_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_PAGE_ACTIONS_BRIDGE_H_

#include <windows.h>
#include <cstdint>

#if defined(AVEN_DESKTOP)
#include "base/memory/raw_ptr_exclusion.h"
#define AVEN_TOOL_BORROWED RAW_PTR_EXCLUSION
#else
#define AVEN_TOOL_BORROWED
#endif

namespace aven {

enum class PageAction {
  kOpen,
  kDismiss,
  kZoomOut,
  kResetZoom,
  kZoomIn,
  kDevTools,
  kCertificate,
  kCopyLink,
  kReader,
  kExitReader,
  kToolbarReader,
};

// Optional Page Actions extension. Snapshots and their nested arrays are
// borrowed only during the visitor. Context is valid for the bound owner.
enum class PageTool {
  kRead,
  kShare,
  kSave,
  kPrint,
  kReload,
  kPicture,
  kSettings,
  kExtensions,
  kAdd,
  kRunExtension,
  kPin,
  kAllowAds,
  kAllowTrackers,
  kEnableTransparency,
  kTransparent,
  kCleanup,
  kCSS,
  kReset,
  kUpdate,
  kCounts,
  kReadPins,
  kToolbarExtension
};
struct PageToolChoice {
  const wchar_t* key;
  const wchar_t* title;
  const wchar_t* detail;
  bool selected;
  bool enabled;
  const uint8_t* icon;
  size_t size;
};
struct PageToolState {
  const wchar_t* host;
  const wchar_t* profile;
  const uint8_t* favicon;
  size_t favicon_size;
  int security;
  bool private_page, picture, meeting, can_picture;
  bool blocking, allow_ads, allow_trackers;
  uint64_t ads, trackers;
  bool styles, globally_enabled, transparent, custom, updating;
  const wchar_t* css;
  const wchar_t* status;
  AVEN_TOOL_BORROWED const PageToolChoice* cleanup;
  size_t cleanup_count;
  AVEN_TOOL_BORROWED const PageToolChoice* extensions;
  size_t extension_count;
};
using PageToolVisitor = void (*)(void*, const PageToolState*);
struct PageToolBinding {
  AVEN_TOOL_BORROWED void* owner;
  uint64_t generation;
  bool (*perform)(void*,
                  uint64_t,
                  PageTool,
                  const wchar_t*,
                  bool,
                  void*,
                  PageToolVisitor);
  bool toolbar;
};
using SetPageTools = bool (*)(HWND, void*, const PageToolBinding*);

// Optional live playback snapshots. Strings and images are borrowed only
// during delivery. The token identifies one document, never a sidebar index.
enum class PlaybackCommand {
  kReturn,
  kPrevious,
  kPlay,
  kPause,
  kNext,
  kMute,
  kUnmute,
  kPicture,
  kExitPicture,
  kDismiss
};
struct PlaybackRow {
  uint64_t token;
  const wchar_t* title;
  const uint8_t* favicon;
  size_t favicon_size;
  bool playing, previous, next, toggle, muted, video, picture;
};
using PlaybackAction = bool (*)(void*, uint64_t, PlaybackCommand);
using SetPlayback =
    bool (*)(HWND, void*, void*, PlaybackAction, const PlaybackRow*, size_t);

#undef AVEN_TOOL_BORROWED

// Optional reader extension. All pointers are borrowed for this call only.
struct ReaderBlockDisplay {
  const wchar_t* text;
  bool heading;
};
enum class ReaderEvent { kUnavailable, kAvailable, kShow, kLayout };
struct ReaderDisplay {
  ReaderEvent event;
  double x, y, width, height;
  const wchar_t* host;
  const wchar_t* title;
  size_t count;
};
using SetPinnedReader = bool (*)(HWND,
                                 void*,
                                 const ReaderDisplay*,
                                 const ReaderBlockDisplay*);
inline constexpr char kSetPinnedReaderSymbol[] = "AvenSetPinnedReader1";

struct PageActionDisplay {
  const wchar_t* origin;
  const wchar_t* security;
  int zoom_percent;
  bool insecure;
  bool can_zoom_out;
  bool can_zoom_in;
};

using PageActionCallback = void (*)(void*, PageAction);

struct PageActionsApi {
  void (*bind)(void*, PageActionCallback);
  void (*update)(const PageActionDisplay*);
  bool (*open)();
  bool (*is_open)();
  void (*close)();
};

using GetPageActionsApi = const PageActionsApi* (*)();
inline constexpr char kGetPageActionsApiSymbol[] = "AvenGetPageActionsApi1";

struct PinnedPageActionsApi {
  bool (*bind)(HWND owner, void* context, PageActionCallback action);
  // The strings in display are borrowed for the duration of update.
  bool (*update)(HWND owner, void* context, const PageActionDisplay* display);
  bool (*open)(HWND owner, void* context);
  bool (*can_act)(HWND owner, void* context);
  void (*close)(HWND owner, void* context);
};

using GetPinnedPageActionsApi = const PinnedPageActionsApi* (*)();
inline constexpr char kGetPinnedPageActionsApiSymbol[] =
    "AvenGetPinnedPageActionsApi1";

using SetPinnedPageActionDevTools = bool (*)(HWND owner,
                                             void* context,
                                             bool available);
inline constexpr char kSetPinnedPageActionDevToolsSymbol[] =
    "AvenSetPinnedPageActionDevTools1";

using SetPinnedPageActionCertificate = bool (*)(HWND, void*, bool);
inline constexpr char kSetPinnedPageActionCertificateSymbol[] =
    "AvenSetPinnedPageActionCertificate1";

using SetPinnedPageActionCopy = bool (*)(HWND, void*, bool);
inline constexpr char kSetPinnedPageActionCopySymbol[] =
    "AvenSetPinnedPageActionCopy1";

enum class SitePermissionDecision { kDismiss, kAllow, kAllowOnce, kBlock };
struct SitePermissionDisplay {
  uint64_t token;
  const wchar_t* origin;
  const wchar_t* embedding;
  const wchar_t* message;
  const wchar_t* allow;
  const wchar_t* block;
  bool allows_once;
  bool can_decide;
};
using SitePermissionCallback = void (*)(void*,
                                        uint64_t,
                                        SitePermissionDecision);
using SetPinnedSitePermission = bool (*)(HWND,
                                         void*,
                                         const SitePermissionDisplay*,
                                         SitePermissionCallback);
inline constexpr char kSetPinnedSitePermissionSymbol[] =
    "AvenSetPinnedSitePermission1";

struct PasswordPromptDisplay {
  uint64_t token;
  const wchar_t* origin;
  bool update;
  bool can_save;
};
using PasswordPromptCallback = void (*)(void*, uint64_t, bool);
using SetPinnedPasswordPrompt = bool (*)(HWND,
                                         void*,
                                         const PasswordPromptDisplay*,
                                         PasswordPromptCallback);
inline constexpr char kSetPinnedPasswordPromptSymbol[] =
    "AvenSetPinnedPasswordPrompt1";

using SetPageActionDevTools = void (*)(bool available);
inline constexpr char kSetPageActionDevToolsSymbol[] =
    "AvenSetPageActionDevTools1";

using CanRestorePageFocus = bool (*)(HWND owner);
inline constexpr char kCanRestorePageFocusSymbol[] = "AvenCanRestorePageFocus1";

using CanUsePageHistory = bool (*)(HWND owner);
inline constexpr char kCanUsePageHistorySymbol[] = "AvenCanUsePageHistory1";

}  // namespace aven

#endif
