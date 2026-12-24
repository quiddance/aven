#ifndef AVEN_WINDOWS_SETTINGS_PROFILES_BRIDGE_H_
#define AVEN_WINDOWS_SETTINGS_PROFILES_BRIDGE_H_

#include <windows.h>
#include <stdint.h>
#include <stddef.h>
#if defined(AVEN_DESKTOP)
#include "aven_desktop/profile_settings_core_bridge.h"
#else
#include "../../desktop/prototype/profile_settings_core_bridge.h"
#endif

namespace aven {
enum class ProfileSettingsArea : uint32_t {
  kProfiles,
  kAutofill,
  kAdvanced,
  kImport,
  kExport,
  kRecovery,
  kCount
};

inline bool AllowsProfilePage(ProfileSettingsArea area, int32_t page) {
  switch (area) {
    case ProfileSettingsArea::kProfiles:
      return page >= AVEN_PROFILE_PAGE_PRIVACY &&
             page <= AVEN_PROFILE_PAGE_CLEAR_DATA;
    case ProfileSettingsArea::kAutofill:
      return page == AVEN_PROFILE_PAGE_PASSWORDS ||
             page == AVEN_PROFILE_PAGE_ADDRESSES ||
             page == AVEN_PROFILE_PAGE_PAYMENTS;
    case ProfileSettingsArea::kAdvanced:
      return page == AVEN_PROFILE_PAGE_SETTINGS;
    default:
      return false;
  }
}

enum class ProfileSettingsAvailability : uint32_t {
  kLoading,
  kReady,
  kUnavailable,
  kLocked
};
enum class AutofillPreference : uint32_t {
  kSavePasswords,
  kAutomaticSignIn,
  kAddresses,
  kPayments,
  kPasswordSuggestions
};
struct SettingsProfileDisplay {
  const char* id;
  const wchar_t* name;
  const wchar_t* icon;
  int64_t spaces;
  bool accessible;
};
struct ProfileSettingsDisplay {
  int32_t archive_hours;
  const char* new_document;
  int64_t archived_count;
  bool accessible, can_remove, can_open_pages, operation_pending;
  ProfileSettingsAvailability availability;
  const wchar_t* status;
  const wchar_t* locked_space_name;
};
struct AutofillSettingsDisplay {
  uint64_t revision;
  uint32_t available, controlled,
      values;  // Five bits in AutofillPreference order.
};
using ProfilesSettingsSnapshot = void (*)(void*,
                                          const SettingsProfileDisplay*,
                                          size_t,
                                          const char* selected,
                                          const ProfileSettingsDisplay&,
                                          const AutofillSettingsDisplay&);
enum class RecoveryFolderStatus : uint32_t {
  kUnavailable,
  kReady,
  kOpened,
  kFailed
};
using RecoveryFolderAction = RecoveryFolderStatus (*)(void* context,
                                                      HWND settings,
                                                      bool open);

struct WorkspaceExportCallbacks {
  void* (*capture)(void*,
                   HWND,
                   void* sink,
                   void (*user_data)(void*, const wchar_t*)) = nullptr;
  decltype(&aven_core_workspace_export_write) write = nullptr;
  decltype(&aven_core_workspace_export_close) close = nullptr;
  explicit operator bool() const { return capture && write && close; }
  bool operator==(const WorkspaceExportCallbacks&) const = default;
};

struct ImportHistoryStatus {
  int32_t saved = 0, skipped = 0, duplicates = 0;
  bool done = false, failed = false;
};

struct BookmarkImportCallbacks {
  decltype(&aven_core_bookmark_parse) parse = nullptr;
  decltype(&aven_core_bookmark_close) close = nullptr;
  bool (*targets)(void*, HWND, void*, AvenBookmarkDestination) = nullptr;
  bool (*apply)(void*,
                HWND,
                void*,
                const char*,
                const char*,
                bool,
                void*,
                AvenBookmarkSummary) = nullptr;
  decltype(&aven_core_browser_import_candidate) candidate = nullptr;
  decltype(&aven_core_browser_import_add) add = nullptr;
  decltype(&aven_core_browser_import_close) release = nullptr;
  bool (*apply_profiles)(void*, HWND, void*, bool, void*, AvenBrowserSpace) =
      nullptr;
  decltype(&aven_core_browser_import_source) source = nullptr;
  decltype(&aven_core_browser_import_icon) icon = nullptr;
  decltype(&aven_core_read_browser_favicons) favicons = nullptr;
  decltype(&aven_core_gecko_bookmark_import) gecko = nullptr;
  decltype(&aven_core_history_import_query) query = nullptr;
  decltype(&aven_core_history_import_visit) validate = nullptr;
  void* (*save_history)(void*,
                        HWND,
                        void* draft,
                        const char* profile,
                        void* rows,
                        void (*emit)(void*, void*, AvenHistoryVisit)) = nullptr;
  ImportHistoryStatus (*history_status)(void*) = nullptr;
  void (*close_history)(void*) = nullptr;
  bool history() const {
    return source && query && validate && save_history && history_status &&
           close_history;
  }
  bool profiles() const {
    return candidate && add && release && apply_profiles;
  }
  explicit operator bool() const { return parse && close && targets && apply; }
  bool operator==(const BookmarkImportCallbacks&) const = default;
};

// Management requires read plus all draft callbacks. The full preference/page
// group is optional and is exposed only when its complete callback set exists.
struct ProfilesSettingsCallbacks {
  // Reads are passive/background-safe. Initial null profile means this owner's
  // active Space profile. Explicit missing IDs never fall back or retarget.
  bool (*read)(void*,
               HWND,
               ProfileSettingsArea,
               const char*,
               void*,
               ProfilesSettingsSnapshot);
  bool (*set_archive_hours)(void*,
                            HWND,
                            const char*,
                            int32_t expected,
                            int32_t value,
                            void*,
                            void (*error)(void*, const wchar_t*));
  bool (*set_document)(void*,
                       HWND,
                       const char*,
                       const char* expected,
                       const char* value,
                       void*,
                       void (*error)(void*, const wchar_t*));
  bool (*set_autofill)(void*,
                       HWND,
                       const char*,
                       uint64_t revision,
                       AutofillPreference,
                       bool,
                       void*,
                       void (*error)(void*, const wchar_t*));
  bool (*open_page)(void*,
                    HWND,
                    ProfileSettingsArea,
                    const char*,
                    int32_t page,
                    void*,
                    void (*error)(void*, const wchar_t*));
  bool (*open_locked_space)(void*, HWND, ProfileSettingsArea, const char*);
  void* (*open_draft)(void*, HWND, const char*, int32_t kind);
  bool (*read_draft)(void*, HWND, void*, void*, AvenCoreProfileEditVisitor);
  bool (*edit_draft)(void*,
                     HWND,
                     void*,
                     const char*,
                     const char*,
                     void*,
                     AvenCoreProfileEditVisitor);
  bool (*save_draft)(void*,
                     HWND,
                     void*,
                     void*,
                     void (*saved)(void*, const char*),
                     void (*error)(void*, const wchar_t*));
  void (*close_draft)(void*);
  BookmarkImportCallbacks bookmarks{};
  WorkspaceExportCallbacks workspace_export{};
  RecoveryFolderAction recovery_folder = nullptr;
  bool operator==(const ProfilesSettingsCallbacks&) const = default;
};
struct PinnedSettingsProfilesApi {
  uint32_t version, size;
  bool (*bind)(HWND owner, void* context, ProfilesSettingsCallbacks);
  bool (*admit)(HWND owner,
                void* context,
                HWND settings,
                ProfileSettingsArea,
                const char* profile,
                bool editing,
                bool editing_draft);
  bool (*refresh)(HWND owner, void* context);
  bool (*hide_for_management)(HWND owner,
                              void* context,
                              HWND settings,
                              ProfileSettingsArea,
                              const char* profile);
  bool (*offer_import)(HWND owner, void* context, void (*open)(void*));
  bool (*start_import)(HWND owner, void* context);
};
using GetPinnedSettingsProfilesApi = const PinnedSettingsProfilesApi* (*)();
inline constexpr uint32_t kPinnedSettingsProfilesVersion = 6;
inline constexpr char kGetPinnedSettingsProfilesApiSymbol[] =
    "AvenGetPinnedSettingsProfilesApi1";
}  // namespace aven
#endif
