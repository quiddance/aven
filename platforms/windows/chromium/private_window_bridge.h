#ifndef AVEN_WINDOWS_CHROMIUM_PRIVATE_WINDOW_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_PRIVATE_WINDOW_BRIDGE_H_

#include "ui_bridge.h"

namespace aven {

struct PrivateWindowKey {
  HWND window;
  uint64_t generation;
  bool operator==(const PrivateWindowKey&) const = default;
};

struct PrivateWindowCallbacks {
  UiCallbacks browser;
  void (*closed)(void*, PrivateWindowKey, bool return_focus);
  void (*unload_result)(void*, PrivateWindowKey, uint64_t prompt, bool allow);
};

// Optional Copy Link callback; no URL crosses into UI or persistent storage.
using PrivateCopyCallback = bool (*)(void*, PrivateWindowKey);
using BindPrivateCopy = bool (*)(PrivateWindowKey, void*, PrivateCopyCallback);
inline constexpr char kBindPrivateCopySymbol[] = "AvenBindPrivateCopy1";

// Optional owner-keyed Find controls; the original window table stays stable.
struct PrivateFindApi {
  bool (*show)(PrivateWindowKey, void* context, bool focus);
  void (*hide)(PrivateWindowKey, void* context);
  void (*result)(PrivateWindowKey, void* context, int total, int ordinal);
};
using GetPrivateFindApi = const PrivateFindApi* (*)();
inline constexpr char kGetPrivateFindApiSymbol[] = "AvenGetPrivateFindApi1";

struct PrivateWindowPage {
  const wchar_t* title;
  const wchar_t* address;
  const wchar_t* status;
  bool back;
  bool forward;
  bool insecure;
  bool mounted;
  bool ready;
};

struct PrivateWindowApi {
  void (*bind)(void*, void (*open)(void*));
  PrivateWindowKey (*open)(HWND owner, bool right, PrivateWindowCallbacks);
  void (*activate)(PrivateWindowKey);
  void (*close)(PrivateWindowKey);
  bool (*park_primary)(HWND owner, PrivateWindowKey);
  bool (*restore_primary)(HWND owner, bool activate);
  void (*update)(PrivateWindowKey, PrivateWindowPage);
  void (*sidebar)(PrivateWindowKey, bool visible);
  void (*command_bar)(PrivateWindowKey, const wchar_t* text);
  void (*unload)(PrivateWindowKey, uint64_t prompt, bool reload);
};

// An optional, keyed full-page update adds selected-page loading without
// changing the legacy payload or table. False requires a legacy Reload update.
using UpdatePinnedPrivateWindowPage = bool (*)(PrivateWindowKey,
                                               PrivateWindowPage,
                                               bool loading);
// Argument zero remains explicit Reload. Only an accepted keyed update lets
// the private navigation button request the current Reload/Stop presentation.
inline constexpr size_t kPrivateNavigationButtonArgument = 1;
inline constexpr char kUpdatePinnedPrivateWindowPageSymbol[] =
    "AvenUpdatePinnedPrivateWindowPage1";

// Optional keyed native-page publication. Null enrolls native ownership and
// restores the full UI underlay; a viewport must match current owner geometry.
using PresentPinnedPrivateWindowPage = bool (*)(PrivateWindowKey,
                                                void* context,
                                                HWND viewport);
inline constexpr char kPresentPinnedPrivateWindowPageSymbol[] =
    "AvenPresentPinnedPrivateWindowPage1";

using GetPrivateWindowApi = const PrivateWindowApi* (*)();
inline constexpr char kGetPrivateWindowApiSymbol[] = "AvenGetPrivateWindowApi1";

struct PinnedPrivateWindowApi {
  bool (*bind)(HWND owner, void* context, void (*open)(void*));
  PrivateWindowKey (*open)(HWND owner,
                           void* context,
                           bool right,
                           PrivateWindowCallbacks callbacks);
  void (*abort)(PrivateWindowKey);
};

using GetPinnedPrivateWindowApi = const PinnedPrivateWindowApi* (*)();
inline constexpr char kGetPinnedPrivateWindowApiSymbol[] =
    "AvenGetPinnedPrivateWindowApi1";

// WinUI borrows these strings during synchronization and copies the snapshot.
struct PrivateTabRow {
#if defined(AVEN_DESKTOP)
  RAW_PTR_EXCLUSION
#endif
  const char* id;
#if defined(AVEN_DESKTOP)
  RAW_PTR_EXCLUSION
#endif
  const wchar_t* title;
  bool selected;
};

// Uses the existing PrivateWindowCallbacks::browser.context. The UUID is
// borrowed for the callback and is null for kNewTab. kClose requests consent
// and retirement from the page owner. Only a later snapshot removes the row.
using PrivateTabAction = void (*)(void*, PrivateWindowKey, Action, const char*);

// Call on the owning UI sequence with a complete ordered UUID snapshot (empty
// is valid). The same callback belongs to this key until the window retires.
// Older callers can continue to use the single-page PrivateWindowApi.
using SyncPrivateWindowTabs = bool (*)(PrivateWindowKey,
                                       const PrivateTabRow*,
                                       size_t,
                                       PrivateTabAction);
inline constexpr char kSyncPrivateWindowTabsSymbol[] =
    "AvenSyncPrivateWindowTabs1";

using PrivateDownloadAction = void (*)(void* context,
                                       PrivateWindowKey,
                                       DownloadAction,
                                       uint64_t transfer_id);

// Rows are borrowed for this call. A positive binding uses the existing
// browser context and one action callback for the lifetime of this key.
// Null action with no rows, zero active and -1 progress revokes the binding.
using SyncPinnedPrivateWindowDownloads = bool (*)(PrivateWindowKey,
                                                  const DownloadDisplay*,
                                                  size_t count,
                                                  size_t active,
                                                  double progress,
                                                  PrivateDownloadAction);
inline constexpr char kSyncPinnedPrivateWindowDownloadsSymbol[] =
    "AvenSyncPinnedPrivateWindowDownloads1";

}  // namespace aven

#endif
