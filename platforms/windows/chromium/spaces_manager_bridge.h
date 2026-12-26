#ifndef AVEN_WINDOWS_CHROMIUM_SPACES_MANAGER_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_SPACES_MANAGER_BRIDGE_H_

#include "ui_bridge.h"
#include "sidebar_favicon_bridge.h"
#include "pinned_folder_bridge.h"

#if defined(AVEN_DESKTOP)
#include "base/memory/raw_ptr_exclusion.h"
#define AVEN_SPACES_BORROWED RAW_PTR_EXCLUSION
#else
#define AVEN_SPACES_BORROWED
#endif

namespace aven {

enum class SpacesManagerAction : uint32_t {
  kSelectTab,
  kCloseTab,
  kCopyLink,
  kShare,
  kChangeTabIcon,
  kRenameTab,
  kToggleMute,
  kReplacePinnedURL,
  kEditPinnedURL,
  kOpenSplit,
  kDuplicateTab,
  kShowTabInWindow,
  kSetWebsiteProfile,
  kMoveTab,
  kCheckMoveTab,
  kPinTab,
  kUnpinTab,
  kMakeEssential,
  kClearTabs,
  kToggleFolder,
  kRenameFolder,
  kChangeFolderIcon,
  kRemoveFolder,
  kCreateFolder,
  kCreateSpace,
  kCreateProfile,
  kAssignProfile,
  kMoveSpaceLeft,
  kMoveSpaceRight,
  kExportSpace,
  kDeleteSpace,
  kEditSpace,
  kProtectSpace,
  kUnlockSpace,
  kLockSpace,
  kRemoveProtection,
  kValidateSecret,
  kCancelRequest,
  kReturnPinnedURL,
  kDissolveSplit,
  kCloseSplit,
  kGroupTabs,
  kValidateName,
  kInstallStorageSupport,
  kReadAuthentication,
  kCopySpaceLinks,
  kShareSpaceLinks,
  kCreateSpaceDraft,
  kResetSpacePins = 48,
  kCheckGroupTabs = 49,
  kCheckSelection = 50,
  kMoveSelection,
  kCloseSelection,
};

constexpr uint64_t SpacesManagerCapability(SpacesManagerAction action) {
  static_assert(static_cast<uint32_t>(SpacesManagerAction::kCloseSelection) <
                56);
  const auto value = static_cast<uint32_t>(action);
  return value <= static_cast<uint32_t>(SpacesManagerAction::kCloseSelection)
             ? uint64_t{1} << value
             : 0;
}

// Presentation facts share the existing mask without changing its ABI shape.
inline constexpr uint64_t kSpacesSharedEssential = uint64_t{1} << 54;
static_assert(kSpacesSharedEssential >
              SpacesManagerCapability(SpacesManagerAction::kCloseSelection));
inline constexpr uint64_t kSpacesStorageRequired = uint64_t{1} << 56;
inline constexpr uint64_t kSpacesStorageReady = uint64_t{1} << 57;
inline constexpr uint64_t kSpacesStorageEncrypted = uint64_t{1} << 58;
inline constexpr uint64_t kSpacesStorageLegacy = uint64_t{1} << 59;
inline constexpr uint64_t kSpacesStorageSealing = uint64_t{1} << 60;
// Only the current style draft may follow this publication to a new ticket.
// This is a presentation fact, never an action or an accepted old ticket.
inline constexpr uint64_t kSpacesEditorCurrent = uint64_t{1} << 61;
static_assert(kSpacesEditorCurrent > kSpacesStorageSealing &&
              kSpacesEditorCurrent > SpacesManagerCapability(
                                         SpacesManagerAction::kCloseSelection));
inline constexpr uint64_t kSpacesStorageRetrying = uint64_t{1} << 55;
inline constexpr uint64_t kSpacesStorageSealed = uint64_t{1} << 62;
inline constexpr uint64_t kSpacesResetUnlock = uint64_t{1} << 63;
static_assert(kSpacesStorageRetrying > SpacesManagerCapability(
                                           SpacesManagerAction::kCloseSelection));

enum class SpacesManagerPlacement : uint32_t {
  kUnchanged,
  kEssentials,
  kPins,
  kFolder,
  kTabs,
  // Anchor is the preceding pin or folder, including in a partial branch.
  kAfterPinnedSibling,
};

enum class SpacesManagerProtectionMethod : uint32_t {
  kNone,
  kDeviceOwner,
  kPassword,
};

struct SpacesManagerProfile {
  const char* id;
  const wchar_t* name;
  const wchar_t* icon;
};

struct SpacesManagerRow {
  SidebarRowDisplay display;
  uint64_t ticket;
  const char* folder_id;
  const wchar_t* url;
  const wchar_t* pinned_url;
  const char* website_profile;
  bool muted;
  bool pin_away;
  bool pin_close_removes;
  uint64_t capabilities;
};

struct SpacesManagerAuthentication {
  bool known = false;
  bool hardware = false;
  uint32_t mode = 0;
  bool password_enabled = false;
  bool presence_enabled = false;
  bool fallback_required = false;
  uint64_t password_retry_until = 0;
  uint64_t presence_retry_until = 0;
  bool recovery_required = false;
  AVEN_SPACES_BORROWED const wchar_t* error = nullptr;
};

struct SpacesManagerColumn {
  const char* id;
  const char* profile_id;
  const wchar_t* name;
  const wchar_t* symbol;
  const wchar_t* profile_name;
  const wchar_t* tint;
  bool selected;
  bool protected_space;
  bool locked;
  bool can_move_left;
  bool can_move_right;
  bool can_delete;
  bool can_export;
  uint64_t ticket;
  uint64_t capabilities;
  SpacesManagerProtectionMethod method;
  SpaceStyleDisplay style;
  AVEN_SPACES_BORROWED const SpacesManagerRow* rows;
  size_t row_count;
  AVEN_SPACES_BORROWED const SidebarFaviconDisplay* favicons;
  size_t favicon_count;
  PinnedFolderCallbacks folder_callbacks;
  AVEN_SPACES_BORROWED const SpacesManagerProfile* profiles;
  size_t profile_count;
  SpacesManagerAuthentication authentication;
};

struct SpacesManagerProtectionState {
  bool supports_device_auth;
  bool busy;
  const char* pending_space;
  const wchar_t* error;
  bool supports_hardware_auth = false;
};

struct SpacesManagerRequest {
  uint64_t ticket;
  uint64_t request;
  SpacesManagerAction action;
  const char* source_space;
  const char* row;
  const char* destination_space;
  const char* folder;
  const char* anchor;
  SpacesManagerPlacement placement;
  const wchar_t* text;
  uint64_t text_count;
  const wchar_t* argument;
  uint64_t argument_count;
  SpacesManagerProtectionMethod method;
  uint32_t credential = 1;
  uint32_t protection_mode = 3;
};

struct SpacesManagerResult {
  uint64_t request;
  bool busy;
  bool succeeded;
  const wchar_t* message;
};

// The callback reports admission only. Native completion closes the manager
// after successful tab activation; other commands retain the manager. IDs and
// tickets must still match the exact regular owner and Core snapshot. Secrets
// are borrowed only during validation/submit, immediately cleared by UI on
// submit, never published. Cancel addresses the exact pending request serial.
// ValidateSecret and CheckMoveTab return eligibility without mutation.
using SpacesManagerCallback = bool (*)(void*, const SpacesManagerRequest&);
using SpacesManagerCommitStyle = bool (*)(void*,
                                          uint64_t,
                                          const SpaceStyleDisplay&);

// Optional regular-owner capability. All arrays/strings are borrowed for each
// call. UI copies presentation facts; it grants no access from their contents.
// Locked columns always have zero rows. Null callback retires the binding.
struct SpacesManagerApi {
  uint32_t version;
  uint32_t size;
  bool (*bind)(HWND, void*, SpacesManagerCallback, SpacesManagerCommitStyle);
  bool (*update)(HWND,
                 void*,
                 const SpacesManagerColumn*,
                 size_t,
                 const SpacesManagerProfile*,
                 size_t,
                 const SpacesManagerProtectionState&,
                 const SpacesManagerResult&,
                 const wchar_t* status);
  // Exact mounted form/request, lock view or manager/menu intent only. This
  // read-only query never dispatches back into native or activates an owner.
  bool (*can_invoke)(HWND, void*, uint64_t request);
};

inline constexpr uint32_t kSpacesManagerVersion = 3;

inline bool ValidSpacesManagerApi(const SpacesManagerApi* api) {
  return api && api->version == kSpacesManagerVersion &&
         api->size == sizeof(SpacesManagerApi) && api->bind && api->update &&
         api->can_invoke;
}

using GetSpacesManagerApi = const SpacesManagerApi* (*)();
inline constexpr char kGetSpacesManagerApiSymbol[] = "AvenGetSpacesManagerApi3";

// Synchronous selection projection. Strings are borrowed UTF-8, and the sink
// receives a CSV in display order. Mutations use the regular Space ticket.
using SidebarSelectionCallback = bool (*)(void*,
                                          const char* space,
                                          const char* active,
                                          const char* clicked,
                                          const char* ordered_csv,
                                          const char* selected_csv,
                                          int32_t modifiers,
                                          void* sink,
                                          void (*visit)(void*, const char*));

struct SidebarSelectionApi {
  uint32_t version;
  uint32_t size;
  bool (*bind)(HWND, void*, SidebarSelectionCallback);
  bool (*close)(HWND, void*);
};

using GetSidebarSelectionApi = const SidebarSelectionApi* (*)();
inline constexpr char kGetSidebarSelectionApiSymbol[] =
    "AvenGetSidebarSelectionApi1";

}  // namespace aven

#undef AVEN_SPACES_BORROWED

#endif  // AVEN_WINDOWS_CHROMIUM_SPACES_MANAGER_BRIDGE_H_
