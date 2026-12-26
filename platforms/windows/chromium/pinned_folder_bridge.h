#ifndef AVEN_WINDOWS_CHROMIUM_PINNED_FOLDER_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_PINNED_FOLDER_BRIDGE_H_

#include <windows.h>

#include <cstddef>
#include <cstdint>
#include <type_traits>

#if defined(AVEN_DESKTOP)
#include "base/memory/raw_ptr_exclusion.h"
#define AVEN_FOLDER_BORROWED RAW_PTR_EXCLUSION
#else
#define AVEN_FOLDER_BORROWED
#endif

namespace aven {

enum class PinnedFolderRowKind : uint32_t { kFolder, kMember, kDestination };
inline constexpr uint32_t kPinnedFolderCanCreate = 1u << 6;
inline constexpr uint32_t kPinnedFolderCanPromote = 1u << 7;
inline constexpr uint32_t kPinnedFolderSelected = 1u << 0;
inline constexpr uint32_t kPinnedFolderCollapsed = 1u << 1;
inline constexpr uint32_t kPinnedFolderManaged = 1u << 13;
inline constexpr uint32_t kPinnedFolderPinned = 1u << 2;
inline constexpr uint32_t kPinnedFolderUnsupported = 1u << 3;
inline constexpr uint32_t kPinnedFolderPendingNavigation = 1u << 4;
inline constexpr uint32_t kPinnedFolderSelectAvailable = 1u << 5;
inline constexpr uint32_t kPinnedFolderFlags =
    ((1u << 8) - 1) | kPinnedFolderManaged;
inline constexpr size_t kPinnedFolderImageByteLimit = 1u << 20;

// All pointers are borrowed for one synchronous visitor call. Header scope is
// Space/Space Profile; member scope is Folder/resolved tab Profile. Image bytes
// are copied caches, never a fetch; saved bytes may use a native encoding.
struct PinnedFolderRow {
  PinnedFolderRowKind kind;
  AVEN_FOLDER_BORROWED const char* id;
  AVEN_FOLDER_BORROWED const char* container_id;
  AVEN_FOLDER_BORROWED const char* profile_id;
  AVEN_FOLDER_BORROWED const wchar_t* title;
  AVEN_FOLDER_BORROWED const wchar_t* url;
  AVEN_FOLDER_BORROWED const wchar_t* icon;
  uint32_t flags;
  uint32_t has_visited;
  double visited_seconds;
  // 0: query unavailable; 1: query succeeded, including an empty image.
  uint32_t favicon_available;
  AVEN_FOLDER_BORROWED const uint8_t* live_image;
  size_t live_image_size;
  AVEN_FOLDER_BORROWED const uint8_t* saved_image;
  size_t saved_image_size;
  // Positive supported-away fact only. Empty does not establish a home state
  // or grant Return authority; this first API does not dispatch member Return.
  AVEN_FOLDER_BORROWED const wchar_t* return_url;
};

enum class PinnedFolderEdit : uint32_t {
  kRename,
  kIcon,
  kRemoveKeepPins,
  kNewSubfolder,
  kMove,
  kIndent,
  kOutdent
};
enum class PinnedFolderEditResult : uint32_t {
  kDone,
  kStale,
  kRetry,
  kInvalidValue
};

using VisitPinnedFolderRow = void (*)(void*, const PinnedFolderRow&);
using QueryPinnedFolder = uint64_t (*)(void*,
                                       HWND,
                                       const char* folder,
                                       uint64_t header_ticket,
                                       void* visitor_context,
                                       VisitPinnedFolderRow);
using ValidatePinnedFolder = bool (*)(void*, HWND, uint64_t session);
using PreparePinnedFolderSelection = uint64_t (*)(void*,
                                                  HWND,
                                                  uint64_t session,
                                                  const char* member);
using CommitPinnedFolderSelection = bool (*)(void*, HWND, uint64_t intent);
using EditPinnedFolder = PinnedFolderEditResult (*)(void*,
                                                    HWND,
                                                    uint64_t session,
                                                    PinnedFolderEdit,
                                                    const wchar_t* value);
using CancelPinnedFolder = void (*)(void*,
                                    HWND,
                                    uint64_t token,
                                    bool restore_focus);

inline constexpr uint32_t kPinnedFolderVersion = 1;
struct PinnedFolderCallbacks {
  uint32_t version;
  size_t size;
  AVEN_FOLDER_BORROWED void* context;
  QueryPinnedFolder query;
  ValidatePinnedFolder validate;
  PreparePinnedFolderSelection prepare_select;
  CommitPinnedFolderSelection commit_select;
  EditPinnedFolder edit;
  CancelPinnedFolder cancel;
};

// Owner-thread only, no exceptions cross this boundary. Query returns a
// nonreused token only for a complete snapshot; zero discards every copied row.
// An exact header plus zero members is successful empty. Visitors only copy.
// All-null function slots revoke this exact HWND/context before teardown;
// version, size and context remain populated for that authenticated revocation.
struct PinnedFolderApi {
  uint32_t version;
  size_t size;
  bool (*bind)(HWND, const PinnedFolderCallbacks&);
  // Passive presentation/data permission, including an authenticated owned
  // drop presentation. Session zero means the exact pending mounted source.
  bool (*can_present)(HWND,
                      void* context,
                      const char* folder,
                      uint64_t header_ticket,
                      uint64_t session);
  // Selection/edit/search-focus permission. This additionally excludes an
  // unrelated rename or any pending/active/finishing drag. It grants no Core
  // or member authority by itself.
  bool (*can_invoke)(HWND, void* context, uint64_t session);
  // Retires only the matching local session/accepted intent, never a successor.
  bool (*retire)(HWND, void* context, uint64_t token);
  // Replaces display data and authority without recreating the search control
  // or changing query/caret/focus/scroll. Both tokens name this exact local
  // presentation; no action/validation callback runs during the borrowed call.
  // An unrelated editor/chosen intent refuses. False or reentry retires both
  // exact tokens, never a newer presentation. Old action tokens stay invalid.
  bool (*refresh)(HWND,
                  void* context,
                  uint64_t old_session,
                  uint64_t replacement_session,
                  const PinnedFolderRow* rows,
                  size_t count);
};

// prepare_select consumes the session into a different one-use intent. Only
// the chosen popup's Closed event commits it; ordinary dismissal never selects.
// Cancel of the old session cannot cancel the accepted intent. Explicit abort,
// binding retirement and owner teardown cancel the intent. Commit may start the
// existing guarded asynchronous selection; true does not mean a page loaded.
// IO Retry retains the unchanged edit session/draft; InvalidValue is distinct.
// Focus restoration is requested only after Closed and never selects/loads.

static_assert(std::is_standard_layout_v<PinnedFolderRow> &&
              std::is_trivially_copyable_v<PinnedFolderRow>);
static_assert(std::is_standard_layout_v<PinnedFolderCallbacks> &&
              std::is_trivially_copyable_v<PinnedFolderCallbacks>);
static_assert(std::is_standard_layout_v<PinnedFolderApi> &&
              std::is_trivially_copyable_v<PinnedFolderApi>);

// Optional regular-window capability. Neither existing folder table nor
// SpacesManagerColumn changes size. IDs are borrowed only for this call.
// A check returns 1 on success. Preparing consumes the folder session into
// a one-use intent committed through the existing Closed/cancel protocol.
using PreparePinnedFolderDrop = uint64_t (*)(void*,
                                             HWND,
                                             uint64_t session,
                                             const char* member,
                                             const char* visible_row,
                                             uint64_t row_ticket,
                                             bool incoming,
                                             bool after,
                                             bool prepare);
inline constexpr uint32_t kPinnedFolderDropVersion = 1;
struct PinnedFolderDropApi {
  uint32_t version;
  size_t size;
  bool (*bind)(HWND, void* context, PreparePinnedFolderDrop);
};
static_assert(std::is_standard_layout_v<PinnedFolderDropApi> &&
              std::is_trivially_copyable_v<PinnedFolderDropApi>);
using GetPinnedFolderDropApi = const PinnedFolderDropApi* (*)();
inline constexpr char kGetPinnedFolderDropApiSymbol[] =
    "AvenGetPinnedFolderDropApi1";

using GetPinnedFolderApi = const PinnedFolderApi* (*)();
inline constexpr char kGetPinnedFolderApiSymbol[] = "AvenGetPinnedFolderApi1";

}  // namespace aven

#undef AVEN_FOLDER_BORROWED

#endif  // AVEN_WINDOWS_CHROMIUM_PINNED_FOLDER_BRIDGE_H_
