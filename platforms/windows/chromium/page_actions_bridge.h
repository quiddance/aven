#ifndef AVEN_WINDOWS_CHROMIUM_PAGE_ACTIONS_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_PAGE_ACTIONS_BRIDGE_H_

#include <windows.h>
#include <cstdint>

#if defined(AVEN_DESKTOP)
#include "base/memory/raw_ptr_exclusion.h"
#define AVEN_PAGE_TOOLS_BORROWED RAW_PTR_EXCLUSION
#else
#define AVEN_PAGE_TOOLS_BORROWED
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
  kShare,
  kSave,
  kPrint,
  kMute,
  kUnmute,
  kSiteSettings,
  kAllowAds,
  kBlockAds,
  kAllowTrackers,
  kBlockTrackers,
  kEnableTransparency,
  kDisableTransparency,
  kReload,
  kReader,
  kExitReader,
  kToolbarReader,
  kPanelClosed,
  kOpenFile,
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
  kToolbarExtension,
  kCanShare,
  kAppearance,
  kReadAppearance,
  kHideElement,
  kRestoreElement,
  // Optional read. Only the display status is meaningful. No engine action.
  kReadStreaming,
  // Toolbar only. sink is the center of the source in client DIPs, or
  // null if the source no longer fits. Returns whether the popup remains.
  // With enabled=true the caller provides an ExtensionAnchor for focus return.
  kExtensionAnchor
};
struct ExtensionAnchor {
  POINT center;  // First for older hosts that read only the center.
  bool restore_focus;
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
  uint64_t ads, trackers, requests;
  bool styles, globally_enabled, transparent, custom, updating;
  const wchar_t* css;
  const wchar_t* status;
  AVEN_PAGE_TOOLS_BORROWED const PageToolChoice* cleanup;
  size_t cleanup_count;
  AVEN_PAGE_TOOLS_BORROWED const PageToolChoice* extensions;
  size_t extension_count;
};
using PageToolVisitor = void (*)(void*, const PageToolState*);
struct PageToolBinding {
  AVEN_PAGE_TOOLS_BORROWED void* owner;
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
  // A private kUnavailable may carry a shortcut failure message. Passive
  // extraction and teardown always leave the title null.
  const wchar_t* title;
  size_t count;
};
using SetPinnedReader = bool (*)(HWND,
                                 void*,
                                 const ReaderDisplay*,
                                 const ReaderBlockDisplay*);
inline constexpr char kSetPinnedReaderSymbol[] = "AvenSetPinnedReader2";

using SetPrivateReader = bool (*)(HWND,
                                  uint64_t,
                                  void*,
                                  const ReaderDisplay*,
                                  const ReaderBlockDisplay*);
inline constexpr char kSetPrivateReaderSymbol[] = "AvenSetPrivateReader1";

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

// Optional atomic update. Keep the original display and entry points intact
// for older clients. All strings are borrowed only during this call.
struct PageConnectionDisplay {
  const wchar_t* symbol;
  const wchar_t* detail;
  bool warning;
  bool can_inspect;
  bool read_only;
};

using UpdatePinnedPageActionsFn = bool (*)(HWND,
                                           void*,
                                           const PageActionDisplay*,
                                           const PageConnectionDisplay*);
inline constexpr char kUpdatePinnedPageActionsSymbol[] =
    "AvenUpdatePinnedPageActions2";

// Optional v3 extension. All strings and live PNG bytes are borrowed for the
// duration of the update. A private panel never receives stored site data.
struct PageToolsDisplay {
  AVEN_PAGE_TOOLS_BORROWED const uint8_t* favicon = nullptr;
  size_t favicon_size = 0;
  bool is_private = false;
  bool can_share = false;
  bool can_save = false;
  bool can_print = false;
  bool can_mute = false;
  bool muted = false;
  bool site_settings = false;
  bool styles = false;
  bool global_transparency = false;
  bool transparent = false;
  bool blocking = false;
  bool block_ads = false;
  bool block_trackers = false;
  bool allow_ads = false;
  bool allow_trackers = false;
  AVEN_PAGE_TOOLS_BORROWED const wchar_t* error = L"";
};
#undef AVEN_PAGE_TOOLS_BORROWED
using UpdatePinnedPageToolsFn = bool (*)(HWND,
                                         void*,
                                         const PageActionDisplay*,
                                         const PageConnectionDisplay*,
                                         const PageToolsDisplay*);
inline constexpr char kUpdatePinnedPageToolsSymbol[] =
    "AvenUpdatePinnedPageActions3";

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

// Optional, independent of regular Page Actions. A null decision reports
// actual presentation. Only an explicit button choice may request focus
// restoration after Closed. Display data is borrowed for this call only.
struct ShortcutRouteKey;
using GlancePermissionCallback = bool (*)(ShortcutRouteKey,
                                          uint64_t,
                                          const SitePermissionDecision*,
                                          bool explicit_choice);
using SetGlanceSitePermission = bool (*)(ShortcutRouteKey,
                                         const SitePermissionDisplay*,
                                         bool auto_open,
                                         GlancePermissionCallback);
inline constexpr char kSetGlanceSitePermissionSymbol[] =
    "AvenSetGlanceSitePermission1";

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
