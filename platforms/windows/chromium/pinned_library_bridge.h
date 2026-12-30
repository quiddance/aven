#ifndef AVEN_WINDOWS_CHROMIUM_PINNED_LIBRARY_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_PINNED_LIBRARY_BRIDGE_H_

#include <objidl.h>

#include "download_library_bridge.h"
#include "ui_bridge.h"
#include "sidebar_favicon_bridge.h"

namespace aven {

// Only the modal HWND identified by our PrintDlgW initialization hook
// can temporarily hold Downloads activation. This never grants file access.
inline constexpr wchar_t kDownloadPrintDialog[] = L"Aven.Downloads.PrintDialog";

inline bool IsDownloadPrintDialog(HWND owner, HWND candidate) {
  return owner && candidate &&
         GetPropW(owner, kDownloadPrintDialog) == candidate &&
         GetWindow(candidate, GW_OWNER) == owner &&
         GetWindowThreadProcessId(candidate, nullptr) == GetCurrentThreadId();
}

// Synchronous query to the focused native Folio child only. WPARAM carries
// the virtual key. No pointer or document data crosses the window boundary.
inline constexpr UINT kFolioClaimsShortcut = WM_APP + 0x269;

// Optional, regular-window-only extension. Resolve the current handles
// immediately before use. The pane owns any pending save retry.
using FolioOwner = bool (*)(void* context, void** workspace, void** child);
struct FolioLibraryApi {
  bool (*bind)(HWND, void*, HMODULE, FolioOwner);
  bool (*flush)(HWND, void*);
  void (*activate)(HWND, void*, bool);
};
using GetFolioLibraryApi = const FolioLibraryApi* (*)();
inline constexpr char kGetFolioLibraryApiSymbol[] = "AvenGetFolioLibraryApi1";

// Optional link actions for the local editor. The data object is borrowed
// during capture only. A request number never identifies a document or grants
// access. A detached canvas ignores late completions.
struct FolioLinkActions {
  bool (*capture)(void*, IDataObject*, const char*, uint64_t);
  bool (*open)(void*, const char*);
  void (*drag_address)(void*) = nullptr;
};
struct FolioLinksApi {
  bool (*bind)(HWND, void*, FolioLinkActions);
  void (*finish)(HWND, void*, uint64_t, const uint8_t*, size_t);
};
using GetFolioLinksApi = const FolioLinksApi* (*)();
inline constexpr char kGetFolioLinksApiSymbol[] = "AvenGetFolioLinksApi1";

// Optional native Folio tabs. The context must match the regular Library.
// Calls borrow UTF-8 ids for their duration and use physical client bounds.
// Open and Split address a document. All other actions address a tab.
enum class FolioTabAction {
  kSelect,
  kClose,
  kCloseSelected,
  kOpen,
  kSplit,
  kUnsplit = 9,
  kNextLayout,
  kRotate
};
struct FolioTabDisplay {
  const char* tab;
  const char* document;
  RECT bounds;
  bool selected;
  bool split;
};
using FolioTabsChanged = void (*)(void*, bool promoted);
struct FolioTabsApi {
  bool (*bind)(HWND, void*, FolioTabsChanged);
  bool (*update)(HWND, void*, const FolioTabDisplay*, size_t);
  bool (*action)(HWND, void*, FolioTabAction, const char*);
};
using GetFolioTabsApi = const FolioTabsApi* (*)();
inline constexpr char kGetFolioTabsApiSymbol[] = "AvenGetFolioTabsApi1";

// Optional keyed successor. The context must match this regular owner's
// UiCallbacks. Borrowed rows never outlive a call; callbacks retire with it.
using PinnedLibraryActivation = void (*)(void*, bool active);
struct PinnedLibraryApi {
  bool (*bind)(HWND,
               void*,
               ArchiveActionCallback,
               DownloadLibraryCallback,
               LibrarySectionCallback,
               PinnedLibraryActivation);
  bool (*available)(HWND, void*, bool downloads);
  bool (*open)(HWND, void*, LibrarySection);
  bool (*select)(HWND, void*, LibrarySection, const wchar_t* query);
  bool (*close)(HWND, void*, bool focus_empty);
  bool (*archive)(HWND,
                  void*,
                  const ArchiveRowDisplay*,
                  size_t,
                  const wchar_t*,
                  bool restoring);
  bool (*downloads)(HWND,
                    void*,
                    const CompletedDownloadDisplay*,
                    const uint64_t*,
                    const double*,
                    size_t,
                    const wchar_t*,
                    bool more);
};
using GetPinnedLibraryApi = const PinnedLibraryApi* (*)();
inline constexpr char kGetPinnedLibraryApiSymbol[] = "AvenGetPinnedLibraryApi1";

// Regular library only. V1 Library and CEF archive rows keep their ABI.
// The parallel image and timestamp arrays are borrowed for this call.
using ClearArchiveMenuCallback = bool (*)(void* context, bool activate);
struct ArchiveTools {
  uint32_t version;
  size_t size;
  bool (*bind)(HWND, void*, ClearArchiveMenuCallback);
  void (*cancel)(void* prompt);
  bool (*update)(HWND,
                 void*,
                 const ArchiveRowDisplay*,
                 const SidebarFaviconDisplay*,
                 const double* closed,
                 size_t,
                 const wchar_t*,
                 bool restoring);
};
using GetArchiveTools = const ArchiveTools* (*)();
inline constexpr char kGetArchiveToolsSymbol[] = "AvenGetArchiveTools1";

// Additive full Downloads/Media contract; the published Library table above
// remains unchanged. All strings/arrays and IStream are borrowed for the call.
// UI retains a file stream only through COM AddRef; it never opens a path.
enum class MediaLibraryAction {
  kSelect,
  kKind,
  kState,
  kProfile,
  kReset,
  kMore,
  kOpen,
  kReveal,
  kPause,
  kResume,
  kCancel,
  kCopyLink,
  kRemove,
  kThumbnail,
  kCopyFile,
  kDrag,
  kCanPrintPreview,
};
using MediaLibraryCallback = bool (*)(void*,
                                      MediaLibraryAction,
                                      uint64_t,
                                      const wchar_t*);
enum class MediaPreviewState {
  kNone,
  kLoading,
  kFile,
  kBlocked,
  kProgress,
  kPaused,
  kMissing,
  kIncomplete,
};
struct MediaLibraryRow {
  uint64_t token;
  const wchar_t* name;
  const wchar_t* detail;
  const wchar_t* kind;
  double started, progress;
  int32_t state;
  uint32_t actions;
  bool selected;
};
struct MediaLibraryProfile {
  uint64_t token;
  const wchar_t* title;
  bool selected;
};
struct PinnedMediaLibraryApi {
  bool (*bind)(HWND, void*, MediaLibraryCallback);
  bool (*update)(HWND,
                 void*,
                 LibrarySection,
                 const MediaLibraryRow*,
                 size_t,
                 const MediaLibraryProfile*,
                 size_t,
                 const wchar_t* kind,
                 int32_t state,
                 const wchar_t* message,
                 bool more);
  bool (*preview)(HWND,
                  void*,
                  uint64_t token,
                  MediaPreviewState,
                  const wchar_t* name,
                  const wchar_t* detail,
                  const wchar_t* mime,
                  IStream*,
                  bool thumbnail);
};
using GetPinnedMediaLibraryApi = const PinnedMediaLibraryApi* (*)();
inline constexpr char kGetPinnedMediaLibraryApiSymbol[] =
    "AvenGetPinnedMediaLibraryApi1";

}  // namespace aven
#endif  // AVEN_WINDOWS_CHROMIUM_PINNED_LIBRARY_BRIDGE_H_
