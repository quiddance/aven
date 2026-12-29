#ifndef AVEN_DESKTOP_PROTOTYPE_AVEN_CORE_BRIDGE_H_
#define AVEN_DESKTOP_PROTOTYPE_AVEN_CORE_BRIDGE_H_

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

enum AvenCoreNavigationKind {
  AVEN_CORE_INVALID_NAVIGATION = 0,
  AVEN_CORE_PAGE = 1,
  AVEN_CORE_SEARCH = 2,
};

// UTF-8 input and result. Release the result with aven_core_dispose_string.
char* aven_core_resolve_navigation(const char* input, int32_t* kind);
void aven_core_dispose_string(char* value);

// Optional stateless clipboard policy. UTF-8 text; null, malformed or oversized
// input receives the conservative temporary lifetime. Zero means session-only.
double aven_core_clipboard_temporary_lifetime(const char* text,
                                             uint64_t byte_count);

enum AvenCoreFindAction {
  AVEN_FIND_STOP = 0,
  AVEN_FIND_SEARCH_INITIAL_FORWARD,
  AVEN_FIND_SEARCH_INITIAL_BACKWARD,
  AVEN_FIND_SEARCH_NEXT_FORWARD,
  AVEN_FIND_SEARCH_NEXT_BACKWARD,
};

// Pass the same UTF-8 text to Chromium on SEARCH. Whitespace is significant.
// Null, invalid UTF-8, and empty queries return STOP.
int32_t aven_core_find_action(const char* query, int32_t forward, int32_t next);

enum AvenCorePageSecurity {
  AVEN_PAGE_SECURITY_UNKNOWN = 0,
  AVEN_PAGE_SECURITY_SECURE = 1,
  AVEN_PAGE_SECURITY_WARNING = 2,
  AVEN_PAGE_SECURITY_DANGEROUS = 3,
};

// Optional stateless export. Supply the browser's serialized committed HTTP(S)
// URL without credentials and a finite engine zoom factor in [0.2, 6]. SECURE
// and DANGEROUS require the full Chromium security verdict. SECURE also
// requires HTTPS. CEF callers supply UNKNOWN or WARNING from available facts.
// Both int32_t outputs are required and must be distinct. On success they
// receive 20–600 and 0 or 1. Release the returned UTF-8 title with
// aven_core_dispose_string. Invalid input returns null and zeros present
// outputs.
char* aven_core_page_action_presentation(const char* committed_url,
                                         int32_t security,
                                         double zoom_factor,
                                         int32_t* zoom_percent,
                                         int32_t* insecure);

// Optional rich presentation. Strings are borrowed during a single synchronous
// callback. Same validation as above, plus chrome:// hosts and local files with
// UNKNOWN for read-only information. Invalid inputs never call the visitor.
typedef void (*AvenCorePageActionVisitor)(void* context,
                                          const char* title,
                                          const char* detail,
                                          const char* symbol,
                                          int32_t zoom_percent,
                                          int32_t insecure,
                                          int32_t can_inspect);
void aven_core_visit_page_action_presentation(const char* committed_url,
                                              int32_t security,
                                              double zoom_factor,
                                              int32_t has_certificate,
                                              void* context,
                                              AvenCorePageActionVisitor visit);

// Visible label only. Release with aven_core_dispose_string. Invalid inputs and
// URLs with credentials return null. Never use the display label for
// navigation.
char* aven_core_display_address(const char* visible_url, int32_t show_full_url);

typedef void* AvenCoreDownloadsHandle;

enum AvenCoreDownloadState {
  AVEN_DOWNLOAD_RUNNING = 0,
  AVEN_DOWNLOAD_COMPLETE,
  AVEN_DOWNLOAD_CANCELLED,
  AVEN_DOWNLOAD_INTERRUPTED,
};

enum AvenCoreDownloadFlags {
  AVEN_DOWNLOAD_PAUSED = 1u << 0,
  AVEN_DOWNLOAD_CAN_RESUME = 1u << 1,
  AVEN_DOWNLOAD_BLOCKED = 1u << 2,
  // Projected actions, never supplied on update. Require live engine callback.
  AVEN_DOWNLOAD_CAN_PAUSE = 1u << 3,
  AVEN_DOWNLOAD_CAN_CANCEL = 1u << 4,
  AVEN_DOWNLOAD_CAN_RESUME_NOW = 1u << 5,
  AVEN_DOWNLOAD_CAN_HIDE = 1u << 6,
};

// All admitted active transfers, including rows outside the hover list.
// A negative result means empty or unknown progress. Age is a UTF-8 label
// for Unix seconds, released with aven_core_dispose_string.
double aven_core_downloads_activity(intptr_t count,
                                    const int64_t* received,
                                    const int64_t* totals,
                                    const uint8_t* paused,
                                    int32_t* all_paused);
char* aven_core_download_age(double started, double now);

// Session-only records. Use one handle on the native host's UI thread.
AvenCoreDownloadsHandle aven_core_downloads_open(void);
void aven_core_downloads_close(AvenCoreDownloadsHandle downloads);

// UTF-8 input. The host supplies the actual profile UUID, stable Chromium ID,
// and its own authorized absolute destination. Immutable metadata may be
// omitted after first update. Terminal records reject further updates.
// Negative byte counts normalize to zero. Returns 1 on accepted update.
int32_t aven_core_downloads_update(AvenCoreDownloadsHandle downloads,
                                   uint64_t transfer_id,
                                   const char* profile_id,
                                   const char* name,
                                   const char* path,
                                   const char* source,
                                   const char* mime,
                                   int32_t state,
                                   int64_t received,
                                   int64_t total,
                                   int64_t speed,
                                   uint32_t flags);

// Null or empty profile selects all. Visits newest first. Borrowed strings
// are valid only during the callback. Do not mutate or close in a visitor.
// A negative progress value means indeterminate. Paths are never projected.
typedef void (*AvenCoreDownloadVisitor)(void* context,
                                        uint64_t transfer_id,
                                        const char* profile_id,
                                        const char* name,
                                        int32_t state,
                                        const char* status,
                                        int64_t received,
                                        int64_t total,
                                        int64_t speed,
                                        uint32_t flags,
                                        double progress);
void aven_core_downloads_visit(AvenCoreDownloadsHandle downloads,
                               const char* profile_id,
                               void* context,
                               AvenCoreDownloadVisitor visitor);
double aven_core_downloads_overall_progress(AvenCoreDownloadsHandle downloads,
                                            const char* profile_id);

typedef void* AvenCoreWorkspaceHandle;

// Optional installed Windows owner. Only startup supplies version and marker.
// Dispose the UTF-8 snapshot with aven_core_dispose_string.
char* aven_core_windows_diagnostics(AvenCoreWorkspaceHandle workspace,
                                    int32_t action,
                                    const char* version,
                                    const char* marker);
typedef struct AvenCoreRegularWindow* AvenCoreRegularWindowHandle;

enum AvenCoreWorkspaceStatus {
  AVEN_WORKSPACE_OK = 0,
  AVEN_WORKSPACE_INVALID = 1,
  AVEN_WORKSPACE_UNSUPPORTED = 2,
  AVEN_WORKSPACE_IO_ERROR = 3,
  AVEN_WORKSPACE_BUSY = 4,
};

enum AvenCoreWorkspaceRowKind {
  AVEN_WORKSPACE_SIDEBAR = 0,
  AVEN_WORKSPACE_PROFILE,
  AVEN_WORKSPACE_SPACE,
  AVEN_WORKSPACE_TAB,
  AVEN_WORKSPACE_ESSENTIAL,
  AVEN_WORKSPACE_PIN,
  AVEN_WORKSPACE_FOLDER,
  AVEN_WORKSPACE_FOLDER_TAB,
  AVEN_WORKSPACE_DIVIDER,
  AVEN_WORKSPACE_NEW_TAB,
  AVEN_WORKSPACE_REGULAR,
};

enum AvenCoreWorkspaceRowFlags {
  AVEN_WORKSPACE_SELECTED = 1u << 0,
  AVEN_WORKSPACE_COLLAPSED = 1u << 1,
  AVEN_WORKSPACE_PINNED = 1u << 2,
  AVEN_WORKSPACE_UNSUPPORTED_NAVIGATION = 1u << 3,
  AVEN_WORKSPACE_VISIBLE = 1u << 4,
  AVEN_WORKSPACE_RIGHT = 1u << 5,
  AVEN_WORKSPACE_DEFAULT_PROFILE = 1u << 6,
  AVEN_WORKSPACE_PENDING_WEB_NAVIGATION = 1u << 7,
  AVEN_WORKSPACE_MUTED = 1u << 8,
  AVEN_WORKSPACE_EDIT_PINNED_URL = 1u << 9,
  AVEN_WORKSPACE_REPLACE_PINNED_URL = 1u << 10,
  AVEN_WORKSPACE_SET_WEBSITE_PROFILE = 1u << 11,
  AVEN_WORKSPACE_MOVE_TO_SPACE = 1u << 12,
  // Folder headers and folder detail rows.
  AVEN_WORKSPACE_MANAGED_FOLDER = 1u << 13,
  AVEN_WORKSPACE_PICKED_LOCAL_FILE = 1u << 14,
  AVEN_WORKSPACE_EXPORT_LINK = 1u << 15,
  AVEN_WORKSPACE_SHARED_ESSENTIAL = 1u << 16,
  // Complete tab rows include Essentials embedded in splits.
  AVEN_WORKSPACE_ESSENTIAL_TAB = 1u << 17,
  // Native editor. URL is empty and icon carries the document UUID.
  AVEN_WORKSPACE_FOLIO = 1u << 18,
};

enum AvenCoreWorkspaceAction {
  AVEN_WORKSPACE_ADD_SPACE = 0,
  AVEN_WORKSPACE_SELECT_SPACE,
  AVEN_WORKSPACE_ADD_TAB,
  AVEN_WORKSPACE_SELECT_TAB,
  AVEN_WORKSPACE_UPDATE_TAB,
  AVEN_WORKSPACE_CLOSE_TAB,
  AVEN_WORKSPACE_ADD_FOLDER,
  AVEN_WORKSPACE_TOGGLE_FOLDER,
  AVEN_WORKSPACE_TOGGLE_PINS,
  AVEN_WORKSPACE_PIN_TAB,
  AVEN_WORKSPACE_UNPIN_TAB,
  AVEN_WORKSPACE_MAKE_ESSENTIAL,
  AVEN_WORKSPACE_MOVE_TAB_TO_FOLDER,
  AVEN_WORKSPACE_RENAME_TAB,
  AVEN_WORKSPACE_SET_SIDEBAR_VISIBLE,
  AVEN_WORKSPACE_SET_SIDEBAR_POSITION,
  AVEN_WORKSPACE_RETURN_TO_PINNED_URL,
  AVEN_WORKSPACE_ADD_PROFILE,
  AVEN_WORKSPACE_ADD_TAB_TO_SPLIT,
  AVEN_WORKSPACE_DETACH_SPLIT_PANE,
  AVEN_WORKSPACE_DISSOLVE_SPLIT,
  AVEN_WORKSPACE_SET_SPLIT_LAYOUT,
  AVEN_WORKSPACE_OPEN_IN_SPLIT,
  // Native picker only. id is the expected Space, value the file URL and
  // argument the expected Space profile. Never use for web navigation.
  AVEN_WORKSPACE_OPEN_PICKED_FILE,
  // Only for place_tab_in_window. No explicit destination.
  AVEN_WORKSPACE_INDENT_PIN = 40,
  AVEN_WORKSPACE_OUTDENT_PIN,
};

// Use an absolute path in the app's own profile directory. A handle holds
// exclusive write access until closed. Call on the owning UI thread.
AvenCoreWorkspaceHandle aven_core_workspace_open(const char* path,
                                                 int32_t* status,
                                                 char** error);
// Optional protection-capable client. The native host must have usable lock
// presentation, credential/authentication and profile/page gates before using
// this entry. All protected content starts locked. Old open still refuses it.
AvenCoreWorkspaceHandle aven_core_workspace_open_with_protection(
    const char* path,
    int32_t* status,
    char** error);
// Linux: encrypted payloads require an admitted guardian-owned FUSE directory.
AvenCoreWorkspaceHandle aven_core_workspace_open_with_encrypted_storage(
    const char* path, int32_t* status, char** error);
int32_t aven_core_workspace_admit_encrypted_mount(
    AvenCoreWorkspaceHandle, uint64_t authentication_token, int32_t descriptor);
int32_t aven_core_workspace_retire_encrypted_mount(
    AvenCoreWorkspaceHandle, const char* profile_id);
// Windows-only additions. A pending authentication token binds every operation
// to one exact Space/Profile/enrollment. Handles are borrowed for the call.
// Enable only with the bundled SDK/backend ready, before preparing any proof.
int32_t aven_core_workspace_enable_windows_crypto_storage_v2(AvenCoreWorkspaceHandle);
// State is -1 for a stale/unsupported request, 2 for SDK encrypted storage.
int32_t aven_core_workspace_encrypted_storage_state(AvenCoreWorkspaceHandle,
                                                  uint64_t authentication_token);
// Native must first verify the exact live encrypted provider and its resolved
// mounted profile root. Core duplicates the handle and refuses ordinary folders.
int32_t aven_core_workspace_admit_encrypted_windows_mount(
    AvenCoreWorkspaceHandle, uint64_t authentication_token, uintptr_t directory_handle);
// Native revokes access and drains the profile before prepare. Prepare writes
// the final private payload, seals public metadata, then releases Core's handle.
// The verified ordinary copy must include that final payload. Failure leaves the
// sealed image authoritative; native rolls back only its exact uncommitted copy.
int32_t aven_core_workspace_prepare_windows_storage_removal(
    AvenCoreWorkspaceHandle, uint64_t authentication_token);
int32_t aven_core_workspace_finish_windows_storage_removal(
    AvenCoreWorkspaceHandle, uint64_t authentication_token, uintptr_t directory_handle);
// Call only after the real registered lock/manager binding succeeds. Protected
// auth/writes remain unavailable before this; deferred safe URL migration is
// committed only now. Failed startup/binding closes without rewriting bytes.
int32_t aven_core_workspace_protection_ready(AvenCoreWorkspaceHandle);
int32_t aven_core_workspace_profile_accessible(AvenCoreWorkspaceHandle,
                                               const char* profile_id);
int32_t aven_core_workspace_space_accessible(AvenCoreWorkspaceHandle,
                                             const char* space_id);
// Eligible regular parent for private browsing, excluding every reserved
// protected Profile even when granted. Null means Private Window unavailable.
// The returned UUID uses dispose_string; querying never selects/loads anything.
char* aven_core_workspace_private_window_profile(AvenCoreWorkspaceHandle,
                                                 AvenCoreRegularWindowHandle);
typedef void (*AvenCoreSpaceAuthenticationVisitor)(void*,
                                                   uint64_t token,
                                                   const char* space_id,
                                                   const char* profile_id,
                                                   const char* credential_id,
                                                   int32_t method);
// Read-only identity hints. Token is always zero; this creates no proof/grant.
int32_t aven_core_workspace_inspect_space_protection(
    AvenCoreWorkspaceHandle,
    AvenCoreRegularWindowHandle,
    const char* space_id,
    void*,
    AvenCoreSpaceAuthenticationVisitor);
int32_t aven_core_workspace_begin_space_authentication(
    AvenCoreWorkspaceHandle,
    AvenCoreRegularWindowHandle,
    const char* space_id,
    int32_t purpose,
    void*,
    AvenCoreSpaceAuthenticationVisitor);
int32_t aven_core_workspace_finish_space_authentication(
    AvenCoreWorkspaceHandle,
    AvenCoreRegularWindowHandle,
    uint64_t token,
    int32_t authenticated);
// Empty/null space locks all grants. Also cancels a matching pending request;
// a late authentication completion cannot restore access.
int32_t aven_core_workspace_lock_spaces(AvenCoreWorkspaceHandle,
                                        const char* space_id,
                                        uint64_t preserving_request);
// Optional complete read-only manager projection, including inactive Spaces.
// Column flags: selected1,left2,right4,protected8,locked16,delete32,export64,
// encrypted128,shareableLinks256,resettablePins512.
// Row kinds/flags use the existing Workspace enums; kind TAB rows belonging
// to split members carry metadata only. Profile space_id is empty for the
// ordinary New Space choices, otherwise it identifies a column's choices.
typedef void (*AvenCoreSpacesManagerColumnVisitor)(void*,
                                                   const char* space_id,
                                                   const char* profile_id,
                                                   const char* name,
                                                   const char* symbol,
                                                   const char* profile_name,
                                                   const char* tint,
                                                   uint32_t flags,
                                                   int32_t protection_method);
typedef void (*AvenCoreSpacesManagerRowVisitor)(void*,
                                                int32_t kind,
                                                const char* space_id,
                                                const char* row_id,
                                                const char* folder_id,
                                                const char* profile_id,
                                                const char* title,
                                                const char* url,
                                                const char* icon,
                                                const char* pinned_url,
                                                const char* website_profile,
                                                uint32_t flags,
                                                int32_t muted,
                                                int32_t pin_away);
typedef void (*AvenCoreSpacesManagerProfileVisitor)(void*,
                                                    const char* space_id,
                                                    const char* profile_id,
                                                    const char* name,
                                                    const char* icon);
typedef void (*AvenCoreSpacesManagerSplitVisitor)(void*,
                                                  const char* id,
                                                  const char* anchor,
                                                  int32_t layout,
                                                  const char* selected,
                                                  const char* pane,
                                                  int32_t index);
int32_t aven_core_workspace_visit_spaces_manager(
    AvenCoreWorkspaceHandle,
    AvenCoreRegularWindowHandle,
    void*,
    AvenCoreSpacesManagerColumnVisitor,
    AvenCoreSpacesManagerRowVisitor,
    AvenCoreSpacesManagerProfileVisitor,
    AvenCoreSpacesManagerSplitVisitor,
    uint64_t* workspace_revision,
    uint64_t* rows_revision);
enum AvenCoreSpacesManagerOperation {
  AVEN_SPACES_MOVE_LEFT = 0,
  AVEN_SPACES_MOVE_RIGHT,
  AVEN_SPACES_CREATE_FOLDER,
  AVEN_SPACES_TOGGLE_FOLDER,
  AVEN_SPACES_RENAME_FOLDER,
  AVEN_SPACES_FOLDER_ICON,
  AVEN_SPACES_REMOVE_FOLDER,
  AVEN_SPACES_RENAME_TAB,
  AVEN_SPACES_TAB_ICON,
  AVEN_SPACES_EDIT_PINNED_URL,
  AVEN_SPACES_REPLACE_PINNED_URL,
  AVEN_SPACES_TOGGLE_MUTE,
  AVEN_SPACES_EXPORT_SPACE,
  AVEN_SPACES_CREATE_SPACE,
  AVEN_SPACES_PIN_TAB,
  AVEN_SPACES_UNPIN_TAB,
  AVEN_SPACES_MAKE_ESSENTIAL,
  AVEN_SPACES_OPEN_SPLIT,
  AVEN_SPACES_DISSOLVE_SPLIT,
  AVEN_SPACES_DUPLICATE_TAB,
  AVEN_SPACES_WEBSITE_PROFILE,
  AVEN_SPACES_REPLACE_WEBSITE_PROFILE,
  AVEN_SPACES_CLEAR_ARCHIVE,
  // Read only. Returns UTF-8 text instead of an ID, disposed identically.
  AVEN_SPACES_WEB_LINKS,
  // Read-only UTF-8 JSON with create, top and eligible {id,path} destinations.
  AVEN_SPACES_FOLDER_OPTIONS = 40,
  AVEN_SPACES_CREATE_SUBFOLDER,
  AVEN_SPACES_MOVE_FOLDER,
  AVEN_SPACES_INDENT_FOLDER,
  AVEN_SPACES_OUTDENT_FOLDER,
};
int32_t aven_core_spaces_manager_name_valid(const char* text,
                                            uint64_t byte_count);
// All IDs are current UUIDs. Text uses explicit UTF-8 bytes, capped at64KiB;
// invalid UTF-8/embedded NUL fails. Returned ID/error use dispose_string.
// These pure edits preserve selection, except intentional export/create.
char* aven_core_workspace_apply_spaces_manager(AvenCoreWorkspaceHandle,
                                               AvenCoreRegularWindowHandle,
                                               uint64_t workspace_revision,
                                               uint64_t rows_revision,
                                               int32_t operation,
                                               const char* space_id,
                                               const char* row_id,
                                               const char* target_id,
                                               const char* text,
                                               uint64_t text_count,
                                               int32_t* status,
                                               char** error);
enum AvenCoreSpaceChangeOperation {
  AVEN_SPACE_CHANGE_PROFILE = 0,
  AVEN_SPACE_CHANGE_DELETE,
  AVEN_SPACE_CHANGE_PROTECT,
  AVEN_SPACE_CHANGE_CREATE_PRIVATE,
  AVEN_SPACE_CHANGE_REMOVE_PROTECTION,
  AVEN_SPACE_CHANGE_CREATE_SPACE,
  AVEN_SPACE_CHANGE_TRANSFER,
  AVEN_SPACE_CHANGE_GROUP_TABS,
  AVEN_SPACE_CHANGE_MOVE_TO_SPACE = 8,
  // Phase 0 only. Check transfer eligibility without issuing a ticket,
  // calling the visitor, or replacing a pending change.
  AVEN_SPACE_CHANGE_CHECK_TRANSFER = 9,
  AVEN_SPACE_CHANGE_CLOSE_SELECTION = 10,
  AVEN_SPACE_CHANGE_MOVE_SELECTION = 11,
  // As CREATE_SPACE, with a JSON name field containing name, symbol and
  // optional profileName/profileIcon when no target profile was selected.
  AVEN_SPACE_CHANGE_CREATE_DRAFT = 12,
  AVEN_SPACE_CHANGE_CHECK_GROUP_TABS = 13,
  AVEN_SPACE_CHANGE_RESET_PINS = 14,
};
// Pure window-local selection. Supply non-null UTF-8 strings and
// comma-separated UUIDs. Prefix hidden rows in ordered_csv with '-' to preserve
// selection but exclude them from ranges. active may be empty. Modifiers are
// Ctrl (1), Shift (2), both (3), or prune only (0, empty clicked). Dispose the
// returned ordered UUID list with aven_core_dispose_string. Invalid input
// returns NULL.
char* aven_core_sidebar_selection(const char* space,
                                  const char* active,
                                  const char* clicked,
                                  const char* ordered_csv,
                                  const char* selected_csv,
                                  int32_t modifiers);
typedef void (*AvenCoreSpaceChangeVisitor)(void*,
                                           uint64_t token,
                                           const char* space_id,
                                           const char* target_profile,
                                           const char* credential_id,
                                           int32_t protection_method,
                                           const char* previous_tab,
                                           const char* next_tab,
                                           const char* address,
                                           const char* source_profile);
// Prepare 0, authenticated commit 1, cancel 2. PROTECT uses prepare 3 to
// require retirement of every live page, including Live Folder items with
// an empty next_tab. Legacy prepare 0 refuses PROTECT with managed items.
// Create prepares with an empty Space ID and commits or cancels with
// the returned ID. A header row precedes the retirement rows. New private
// and protected IDs cannot initialize native Profiles until authenticated
// commit. The profile-change API stays separate. Only the exact owner and
// token may commit.
// Batch prepare takes the source Space and a counted name of comma-separated
// tab UUIDs. Close has no destination or placement. Prefix verified unloaded
// pins with '-' to remove them. All close members need retirement. Move uses
// an unmarked list, destination and placement. Only rekeyed tabs retire.
// Placement 5 carries the preceding sibling in before_id. Resolve the next
// saved sibling in folder_id (empty for root), even when it is hidden.
// RESET_PINS takes only a Space. Every pin retires and keeps its saved row.
// Commit and cancel use the Space in the header returned at prepare.
int32_t aven_core_workspace_change_space(AvenCoreWorkspaceHandle,
                                         AvenCoreRegularWindowHandle,
                                         int32_t phase,
                                         int32_t operation,
                                         const char* space_id,
                                         const char* name,
                                         uint64_t name_count,
                                         int32_t protection_method,
                                         const char* row_id,
                                         const char* target_id,
                                         const char* folder_id,
                                         const char* before_id,
                                         int32_t placement,
                                         uint64_t* ticket,
                                         int32_t authenticated,
                                         void*,
                                         AvenCoreSpaceChangeVisitor,
                                         char** error);
void aven_core_workspace_close(AvenCoreWorkspaceHandle workspace);

// Optional read-only projection for a standalone pin away from its saved
// HTTP(S) address in the expected active primary Space. The native host checks
// presentation, live page ownership and profile routing before loading it.
// Release a non-null result with aven_core_dispose_string.
char* aven_core_workspace_pinned_return_url(AvenCoreWorkspaceHandle workspace,
                                            const char* expected_space_id,
                                            const char* tab_id);

// Use only after confirming this standalone pin has no live page or pending
// creation anywhere in the app. Archives its saved destination in the primary
// Workspace. Returns AvenCoreWorkspaceStatus. Free any error with
// aven_core_dispose_string.
int32_t aven_core_workspace_close_unloaded_pin(
    AvenCoreWorkspaceHandle workspace,
    const char* tab_id,
    char** error);

// Optional reorder in the primary Workspace. Both tab IDs must identify
// standalone ordinary rows in the expected active Space. Pass 0 for before or
// 1 for after. The host confirms current row, profile and native page
// ownership. Equivalent moves do not save. Call on the Workspace's owning UI
// thread. Returns AvenCoreWorkspaceStatus. Free any error with
// aven_core_dispose_string.
int32_t aven_core_workspace_reorder_ordinary_tab(
    AvenCoreWorkspaceHandle workspace,
    const char* expected_space_id,
    const char* tab_id,
    const char* anchor_id,
    int32_t after,
    char** error);

// Visit regular Workspace rules in ascending canonical-host order. Borrowed
// strings are valid only in the callback. The callback must not mutate or
// release the Workspace. Profile UUIDs match the existing profile rows.
typedef void (*AvenCoreWebsiteProfileVisitor)(void* context,
                                              const char* canonical_host,
                                              const char* profile_id);
void aven_core_workspace_visit_website_profiles(
    AvenCoreWorkspaceHandle workspace,
    void* context,
    AvenCoreWebsiteProfileVisitor visitor);

// The same host and existing-profile validation used for adding a rule.
int32_t aven_core_workspace_can_assign_website_profile(
    AvenCoreWorkspaceHandle workspace,
    const char* input,
    const char* profile_id);

// Saves an exact-host rule atomically. Null profile_id removes the rule.
// Empty or malformed profile IDs are invalid. Removing an absent rule
// succeeds without a write. Existing tabs and Chromium are untouched.
// Supply valid NUL-terminated UTF-8 strings for the duration of each call.
// Call on the Workspace's owning UI thread. Dispose any error string.
int32_t aven_core_workspace_set_website_profile(
    AvenCoreWorkspaceHandle workspace,
    const char* input,
    const char* profile_id,
    char** error);

// Optional profile-scoped command bar providers in saved display order.
// Borrowed UTF-8 strings are valid only during each synchronous callback.
// Returns AvenCoreWorkspaceStatus, distinguishing an empty list from invalid
// profile/callback or reentrant visitation. Do not mutate or release handles
// in the callback. Call these functions on the Workspace's owning UI thread.
typedef void (*AvenCoreSearchProviderVisitor)(void* context,
                                              const char* provider_id,
                                              const char* name,
                                              const char* query_url);
int32_t aven_core_workspace_visit_search_providers(
    AvenCoreWorkspaceHandle workspace,
    const char* profile_id,
    void* context,
    AvenCoreSearchProviderVisitor visitor);

// Read-only live draft validation. On OK, can_add and duplicate receive 0/1.
// Duplicate names take precedence over an invalid query URL, matching Core's
// case- and diacritic-insensitive name comparison. Invalid drafts return OK
// with can_add 0. Invalid profile/UTF-8, reentrant reads or missing/aliased
// outputs return INVALID and leave both required outputs untouched.
int32_t aven_core_workspace_validate_search_provider(
    AvenCoreWorkspaceHandle workspace,
    const char* profile_id,
    const char* name,
    const char* query_url,
    int32_t* can_add,
    int32_t* duplicate);

// Validates through Core's SearchProvider and duplicate-name policy, then
// atomically saves before publishing. A success returns an owned provider
// UUID. A failure returns null. Dispose the result and any error with
// aven_core_dispose_string. All input strings are NUL-terminated UTF-8 and
// borrowed for the call. Existing tabs, selections and private sessions stay
// unchanged. Both mutations require a current regular profile UUID.
char* aven_core_workspace_add_search_provider(AvenCoreWorkspaceHandle workspace,
                                              const char* profile_id,
                                              const char* name,
                                              const char* query_url,
                                              int32_t* status,
                                              char** error);

// Removes only the provider in that exact profile. A stale or mismatched
// provider UUID is invalid and does not save. Returns AvenCoreWorkspaceStatus.
// Dispose any error with aven_core_dispose_string.
int32_t aven_core_workspace_remove_search_provider(
    AvenCoreWorkspaceHandle workspace,
    const char* profile_id,
    const char* provider_id,
    char** error);

// Get or save only the primary regular window's normal frame. Hosts own the
// coordinate system and platform fit. Disabled session restore is unsupported.
// Get leaves the output pointers untouched unless it succeeds. Call on the
// owning UI thread, and dispose any save error with aven_core_dispose_string.
int32_t aven_core_workspace_get_primary_window_placement(
    AvenCoreWorkspaceHandle workspace,
    double* x,
    double* y,
    double* width,
    double* height);
int32_t aven_core_workspace_set_primary_window_placement(
    AvenCoreWorkspaceHandle workspace,
    double x,
    double y,
    double width,
    double height,
    char** error);

// Open a regular child using the active Space of source_child, or of the
// primary when source_child is null. A supplied child must share this
// Workspace. The new child starts with no tab selected and opening does not
// save. Call on the owning UI thread outside Workspace visitor callbacks.
// Close each child after native teardown. Closing Workspace first leaves its
// children inert until they are individually closed and releases the file lock.
int32_t aven_core_workspace_transfer_window_tab(
    AvenCoreWorkspaceHandle workspace, AvenCoreRegularWindowHandle source,
    AvenCoreRegularWindowHandle target, const char* tab, const char* before,
    int32_t commit);

AvenCoreRegularWindowHandle aven_core_regular_window_open(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle source_child);
void aven_core_regular_window_close(AvenCoreRegularWindowHandle child);

// Optional regular-layout capability. All operations use the owning UI thread.
// Records are CHILD regular windows only; the logical primary has no child
// handle and retains the separate primary frame/hidden inputs. Private,
// Settings, dialogs and Quick View never enter this layout.
//
// Visit snapshots before calling out. The first row has null saved_id and the
// PRIMARY flag; HIDDEN applies only when restorable child records survive.
// Other rows have a borrowed UTF-8 saved UUID and flags0. A non-null frame is
// four borrowed doubles x,y,width,height, valid only during this callback.
// No mutation or handle release is allowed in the visitor. Invalid saved
// geometry projects no frame so the client can use its normal fit/default.
// Restore Session disabled returns UNSUPPORTED with no callbacks. Saved child
// records use Aven's existing first32/first-ID restoration policy.
enum AvenCoreRegularWindowLayoutFlags {
  AVEN_REGULAR_LAYOUT_PRIMARY = 1,
  AVEN_REGULAR_LAYOUT_HIDDEN = 2,
};
typedef void (*AvenCoreRegularWindowLayoutVisitor)(void* context,
                                                   const char* saved_id,
                                                   const double* frame_xywh,
                                                   int32_t flags);
int32_t aven_core_workspace_visit_saved_regular_windows(
    AvenCoreWorkspaceHandle workspace,
    void* context,
    AvenCoreRegularWindowLayoutVisitor visitor);

// Opens one validated saved child selection without saving. Refuses an absent
// saved ID or one already live. Its runtime session ID differs from its stable
// saved ID. Release with the existing regular_window_close after native retire.
// Status/error are optional as on existing creation exports; dispose any error.
AvenCoreRegularWindowHandle aven_core_regular_window_restore(
    AvenCoreWorkspaceHandle workspace,
    const char* saved_id,
    int32_t* status,
    char** error);

// Atomically saves the COMPLETE live-child set, in the supplied order, plus
// the primary normal frame/hidden state. Handles must identify children of
// this exact Workspace; never cast the root Workspace as a child. Foreign,
// stale, repeated or missing live children refuse without saving.
// Count must be nonnegative and match the exact live-child count before any
// array read or checked4*count indexing. Save adds no32-window cap. At count0
// all three arrays may be null;
// otherwise each is required: count handles, count strict0/1 frame_present,
// and4*count doubles. Only present frames are read. Null primary_frame_xywh
// means no saved primary frame. Present frames require finite coordinates and
// positive finite dimensions. primary_hidden is strict0/1; hidden with no live
// child refuses, while visiting an old empty hidden layout projects visible.
// Disabled restore is UNSUPPORTED. Save errors preserve both memory and bytes.
// Returns WorkspaceStatus and optionally an error disposed by the caller.
int32_t aven_core_workspace_save_regular_window_layout(
    AvenCoreWorkspaceHandle workspace,
    const AvenCoreRegularWindowHandle* live_children,
    const int32_t* frame_present,
    const double* frame_xywh,
    int32_t count,
    const double* primary_frame_xywh,
    int32_t primary_hidden,
    char** error);

// Read-only live-page display policy, using AvenCore WindowPageRouting.
// The array contains the COMPLETE current CHILD set in the native host's
// deterministic UI creation order. Core validates the set, not UI chronology.
// The PRIMARY is represented only by index0, never a cast root/child handle.
// visible has child_count+1 strict0/1 entries: primary at0, child[i] at i+1.
// Supply intended browsing-container availability for this page, including
// Library/Reader suppression; never require an already-mounted WebContents.
// Core uses the actual selected/split visible-tab projection. Windows has no
// transient Split-drag preview or Reader projection through this capability.
// focused_index is-1 for no focused owner,0 for primary, otherwise a
// current child index. Count, exact unique set, registered addresses and flags
// are checked before use. All child handle pointers must remain live.
// Core checks each owner's selected/split tab eligibility. Eligible focus
// wins; otherwise order is primary then the supplied native UI order. Nothing
// visible and eligible returns OK with host_index=-1, with no primary fallback.
// host_index is required and initialized-1 on refusal. A null child array is
// valid only at count0; visibility still requires the primary slot. This is a
// policy result, not permission to activate/remount a stale document or owner.
int32_t aven_core_workspace_regular_window_page_host(
    AvenCoreWorkspaceHandle workspace,
    const char* tab_id,
    const AvenCoreRegularWindowHandle* live_children,
    int32_t child_count,
    const int32_t* visible,
    int32_t focused_index,
    int32_t* host_index);

// Optional Core117: append one regular tab in the authenticated visible
// opener's Space without selecting, visiting, rehosting or unloading any
// existing page. Core resolves the opener's explicit/effective and assigned
// Website Profiles in the same save-before-publish transaction. The existing
// row visitor supplies the resulting profile. On native allocation failure the
// saved row stays unloaded. Missing export preserves older clients'
// background-link refusal. No popup adoption.
char* aven_core_workspace_open_background_link_in_window(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle child,
    const char* expected_space,
    const char* opener_tab,
    const char* source_profile,
    const char* address,
    int32_t* status,
    char** error);

// Optional regular renderer-tab adoption. Both this and the renderer-profile
// replacement operation must be present before the host enables adoption.
// Null child is the actual primary; a nonnull child must remain registered to
// this exact workspace. The new native UUID must be unused. Core authenticates
// the opener, its Space and actual regular profile, inherits its binding, and
// applies the shared allowed-URL/about:blank policy. Background (0) and
// foreground (1) require a visible opener. A verified document PiP (2) may
// have a hidden opener. Both foreground routes select directly in the same
// save. Only success authorizes publishing the supplied live WebContents. No
// native reload, clone or profile switch is implied. Dispose returned
// UUID/error.
enum { AVEN_RENDERER_TAB_DOCUMENT_PIP = 2 };
char* aven_core_workspace_adopt_renderer_tab_in_window(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle child,
    const char* expected_space,
    const char* opener_tab,
    const char* actual_source_profile,
    const char* new_page_uuid,
    const char* visible_url,
    const char* title,
    int32_t foreground,
    int32_t* status,
    char** error);

// Only for an adopted regular page whose blocked GET is explicitly reopened
// after that exact page/document's unload consent. Rechecks the saved raw URL,
// owning Space and actual profile, close conflicts and current assigned rule.
// The owner can now have a different Space selected. Core reuses its navigation
// replacement policy, saves once and returns a fresh pending-web UUID; the
// existing visitor supplies its resolved profile. Failure does not authorize
// retiring the live page. The host must initialize that exact regular context
// before its first request, using the existing pending-navigation/ACK contract.
char* aven_core_workspace_replace_renderer_tab_for_profile_in_window(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle child,
    const char* tab_uuid,
    const char* owning_space_uuid,
    const char* actual_source_profile,
    const char* expected_raw_source_url,
    const char* blocked_destination_url,
    int32_t* status,
    char** error);

// Read-only Clear Tabs eligibility. Native supplies fresh actual page media
// facts; an unloaded tab requires proof of no live page/pending creation.
// Null child is primary. A child must remain registered to this workspace and
// have expected_space selected. Profile must match the exact current tab.
// Unknown media bits, malformed identities, close conflicts and invalid owners
// refuse. eligible is required and is initialized to zero before any refusal.
// OK with eligible=0 is a valid pinned/protected tab. This never saves,
// selects, closes or loads; repeat it immediately before the existing
// close/unload plan.
enum AvenCoreTabClearMediaFlags {
  AVEN_TAB_CLEAR_AUDIBLE = 1u << 0,
  AVEN_TAB_CLEAR_MEETING = 1u << 1,
  AVEN_TAB_CLEAR_PICTURE_IN_PICTURE = 1u << 2,
};
int32_t aven_core_workspace_can_clear_tab_in_window(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle child,
    const char* expected_space,
    const char* tab,
    const char* source_profile,
    uint32_t media_flags,
    int32_t* eligible,
    char** error);

// Explicit inactive manager Space; identical shared clear policy.
int32_t aven_core_workspace_can_clear_manager_tab(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle child,
    const char* expected_space,
    const char* tab,
    const char* source_profile,
    uint32_t media_flags,
    int32_t* eligible,
    char** error);

// Optional requester-scoped same-Space placement. VALIDATE is read-only;
// COMMIT repeats its validation and saves before publishing. Only PIN_TAB,
// MAKE_ESSENTIAL and MOVE_TAB_TO_FOLDER are accepted. folder is empty except
// for MOVE_TAB_TO_FOLDER. A same-placement request leaves order/state
// unchanged. Null child denotes the actual primary; nonnull children must
// belong to this workspace and remain registered. Existing action/child-apply
// ABIs are intact.
enum AvenCoreTabPlacementOperation {
  AVEN_TAB_PLACEMENT_VALIDATE,
  AVEN_TAB_PLACEMENT_COMMIT,
};
int32_t aven_core_workspace_place_tab_in_window(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle child,
    enum AvenCoreTabPlacementOperation operation,
    const char* expected_space,
    const char* tab,
    const char* source_profile,
    enum AvenCoreWorkspaceAction placement,
    const char* folder,
    char** error);

// Source-scoped sidebar operations. Null child explicitly denotes the primary;
// a nonnull child must be active and registered to this exact workspace. The
// expected Space must equal that source's current selected Space. No selection
// is changed on another window. The old primary entry points remain intact.
enum AvenCoreRegularSidebarAction {
  AVEN_REGULAR_SIDEBAR_TOGGLE_PINS = 0,
  AVEN_REGULAR_SIDEBAR_TOGGLE_FOLDER = 1,
  AVEN_REGULAR_SIDEBAR_REORDER_BEFORE = 2,
  AVEN_REGULAR_SIDEBAR_REORDER_AFTER = 3,
  AVEN_REGULAR_SIDEBAR_PLACE_BEFORE = 4,
  AVEN_REGULAR_SIDEBAR_PLACE_AFTER = 5,
  AVEN_REGULAR_SIDEBAR_PLACE_FOLDER_FIRST = 6,
  AVEN_REGULAR_SIDEBAR_GROUP_WITH_PIN = 7,
  AVEN_REGULAR_SIDEBAR_PLACE_BEFORE_FOLDER = 8,
  AVEN_REGULAR_SIDEBAR_PLACE_AFTER_FOLDER = 9,
  AVEN_REGULAR_SIDEBAR_VALIDATE_PLACE_BEFORE = 260,
  AVEN_REGULAR_SIDEBAR_VALIDATE_PLACE_AFTER = 261,
  AVEN_REGULAR_SIDEBAR_VALIDATE_PLACE_FOLDER_FIRST = 262,
  AVEN_REGULAR_SIDEBAR_VALIDATE_GROUP_WITH_PIN = 263,
  AVEN_REGULAR_SIDEBAR_VALIDATE_PLACE_BEFORE_FOLDER = 264,
  AVEN_REGULAR_SIDEBAR_VALIDATE_PLACE_AFTER_FOLDER = 265,
};
// Pins: item/anchor null or empty. Folder: item UUID, anchor null or empty.
// Reorder: distinct ordinary item/anchor UUIDs in the expected Space, with the
// same pending/conflict/no-op/save-failure policy as the old primary reorder.
// Folder-first inserts inside a folder. Before/after-folder place a loose
// pin beside it. All three take a folder UUID. Other placements use a tab
// UUID. Validate counterparts perform the same checks without saving or
// changing state. A self-anchor validates the source and is an unchanged
// placement. An error string, when returned, uses aven_core_dispose_string.
int32_t aven_core_workspace_regular_window_sidebar_action(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle child,
    const char* expected_space,
    int32_t kind,
    const char* item,
    const char* anchor,
    char** error);
// Optional source-scoped Duplicate Tab capability. PREPARE is read-only and
// returns the current address and resolved profile. COMMIT requires those exact
// prepared values, appends a fresh ordinary tab using shared policy, selects it
// only in the invoking window, and returns its new ID. Both returned strings
// use aven_core_dispose_string. Failure clears resolved_profile and returns
// null; persistence failure preserves the source, durable workspace and all
// selections.
enum AvenCoreDuplicateTabOperation {
  AVEN_DUPLICATE_TAB_PREPARE = 0,
  AVEN_DUPLICATE_TAB_COMMIT = 1,
};
char* aven_core_workspace_duplicate_tab_in_window(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle child,
    const char* expected_space,
    const char* tab_id,
    int32_t operation,
    const char* expected_address,
    const char* expected_profile,
    char** resolved_profile,
    int32_t* status,
    char** error);

// The shared existing away-from-pin/essential/Split/navigation eligibility
// decides this query. Null is invalid or unavailable; nonnull is an owned UTF-8
// string disposed with aven_core_dispose_string. No workspace mutation occurs.
char* aven_core_workspace_regular_window_pinned_return_url(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle child,
    const char* expected_space,
    const char* tab);

// Optional unloaded-only Return transaction; symbol presence is the capability.
// Null child explicitly selects the primary; nonnull must belong to workspace.
// The selected Space, tab, current URL, saved destination and actual
// initialized regular profile must still match. Only an away standalone
// non-Essential pin with a same-profile HTTP(S) destination is accepted;
// close/Quick View conflicts and pending navigation refuse. The host must first
// prove no live or retained document, creation or lease exists for this tab in
// any regular owner, and keep that proof valid through the synchronous call.
// This is not live-page Return. Saves the home URL/title and selects only in
// the requester atomically; failure preserves workspace bytes and every
// selection. Custom pin metadata and saved history remain intact. Then restore
// that exact tab directly at its home URL; do not first instantiate the old
// away document. Returns WorkspaceStatus; release any error with
// aven_core_dispose_string.
int32_t aven_core_workspace_return_unloaded_pin_in_window(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle child,
    const char* expected_space,
    const char* tab,
    const char* expected_current_url,
    const char* expected_destination,
    const char* actual_profile,
    char** error);

enum AvenCoreSelectedCloseAction {
  AVEN_SELECTED_CLOSE_UNAVAILABLE = -1,
  AVEN_SELECTED_CLOSE_NONE,
  AVEN_SELECTED_CLOSE_WINDOW,
  AVEN_SELECTED_CLOSE_COMMAND_BAR,
  AVEN_SELECTED_CLOSE_LIBRARY,
  AVEN_SELECTED_CLOSE_TAB,
};

// Read-only session relationship. A null window denotes the primary.
// Returns 1 only for the exact link-created child and its current opener.
// The caller must also check both live pages before requesting close.
int32_t aven_core_workspace_matches_opener(AvenCoreWorkspaceHandle workspace,
                                           AvenCoreRegularWindowHandle window,
                                           const char* tab_id,
                                           const char* opener_id);

// Optional read-only Core close policy. A null child uses the primary. Supply
// its exact currently selected tab, or null for no selection. Flags are 0/1.
// A missing handle, mismatched live child/selection or retired snapshot returns
// UNAVAILABLE. All supplied handle pointers must remain live for the call.
// Row-close callers do not use this policy. Call on the owning UI thread.
int32_t aven_core_workspace_selected_close_action(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle child,
    const char* expected_tab_id,
    int32_t command_bar,
    int32_t library);

// Read-only callback: 1 for a live page or pending creation anywhere in this
// regular Workspace, 0 for absent. Do not mutate/release a handle in the call.
typedef int32_t (*AvenCoreTabLoaded)(void* context, const char* tab_id);

// Bind once on workspace open. The read-only callback and its context must
// remain valid until workspace close. Called synchronously on the browser
// executor when reconciling shared shortcuts, including non-Settings edits.
int32_t aven_core_workspace_bind_essential_pages(
    AvenCoreWorkspaceHandle workspace,
    void* context,
    AvenCoreTabLoaded loaded);
enum AvenCoreEssentialContext {
  AVEN_ESSENTIAL_REGULAR = 0,
  AVEN_ESSENTIAL_DETACHED = 1,
  AVEN_ESSENTIAL_RESTORING = 2,
};
// The child handle identifies the opening regular window, null for primary.
// Release the UTF-8 JSON response with aven_core_dispose_string.
char* aven_core_workspace_shared_essentials(AvenCoreWorkspaceHandle workspace,
                                            AvenCoreRegularWindowHandle child,
                                            int32_t context,
                                            const char* request);

// Returns -1 on invalid input, 0 when no open tab remains, 1 otherwise. Uses
// Core's whole-window snapshot: ordinary saved tabs count across all Spaces;
// pins count only when is_loaded says so. The excluded UUID may already have
// been committed closed. Query only after detaching that exact live page.
int32_t aven_core_workspace_has_open_tabs(AvenCoreWorkspaceHandle workspace,
                                          AvenCoreRegularWindowHandle child,
                                          const char* excluding_tab_id,
                                          void* context,
                                          AvenCoreTabLoaded is_loaded);

typedef struct AvenCorePrivateWindow* AvenCorePrivateWindowHandle;

// Open one private session for this regular Workspace, using the active
// Space of source_child or the primary if source_child is null. A supplied
// child must be a live handle from this Workspace. The session copies the
// source profile's local search preferences and sidebar side. It has its
// own in-memory Workspace and remains inert if the regular owner is closed.
// The native host owns the one-window limit for the process, creates a
// separate verified off-the-record context, and closes this handle after
// native teardown. Call on the owning UI sequence. Dispose any error string.
AvenCorePrivateWindowHandle aven_core_private_window_open(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle source_child,
    int32_t* status,
    char** error);
void aven_core_private_window_close(AvenCorePrivateWindowHandle window);

// Both outputs are owned on success and null on failure. The parent UUID is
// for choosing the original native profile, never a private storage key.
// Every private page must be verified by the host against its real off-the-
// record context and the fresh generation returned here. Dispose both strings.
int32_t aven_core_private_window_identity(AvenCorePrivateWindowHandle window,
                                          char** generation,
                                          char** parent_profile_id);

// Returns AvenCoreWorkspaceStatus. On success, both output pointers are
// written, with a null tab ID when the active Space has no selected tab.
// Free both strings with aven_core_dispose_string. Failed calls clear outputs.
int32_t aven_core_regular_window_selection(AvenCoreRegularWindowHandle child,
                                           char** space_id,
                                           char** tab_id);

// Accepts only AVEN_WORKSPACE_SELECT_SPACE and AVEN_WORKSPACE_SELECT_TAB.
// Selection belongs to this child. Shared changes such as tab recency save
// with primary selection before publishing. A child Space switch alone does
// not write. The host owns native page activation and profile checks.
// Returns AvenCoreWorkspaceStatus. Free any error with
// aven_core_dispose_string.
int32_t aven_core_regular_window_select(AvenCoreRegularWindowHandle child,
                                        int32_t action,
                                        const char* id,
                                        char** error);

// Keep the exact live Chromium page leased across all regular windows from
// begin until finish. Ask beforeunload without destroying the page. Block
// competing retire, replacement, reparent, or navigation of the leased page.
// An approved model commit is required before retiring it. Do not use
// CefBrowserHost::CloseBrowser as the preflight. Call on the owning UI thread.
// AVEN_WORKSPACE_BUSY means the tab already awaits a close or owns a Quick
// View that must close first. Release the token or error with dispose_string.
char* aven_core_regular_window_begin_tab_close(
    AvenCoreRegularWindowHandle child,
    const char* tab_id,
    const char* page_generation,
    int32_t* status,
    char** error);

// Pass allowed=0 for veto or cancellation, or allowed=1 for approval of the
// exact still-live page. OK on veto just clears the attempt. On an approved
// call, only OK authorizes retirement. A matching attempt that fails to
// save or goes stale is consumed, and can be retried with a new token.
int32_t aven_core_regular_window_finish_tab_close(
    AvenCoreRegularWindowHandle child,
    const char* tab_id,
    const char* page_generation,
    const char* token,
    int32_t allowed,
    char** error);

// Requester-scoped close lease. Null child means this workspace's primary;
// a nonnull child must belong to workspace. Native page/prompt ownership stays
// with the actual page owner. BEGIN returns an owned token on OK; FINISH must
// use the same workspace/requester, tab/page IDs and token. Requires both
// exports.
char* aven_core_workspace_begin_tab_close_in_window(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle child,
    const char* tab_id,
    const char* page_id,
    int32_t* status,
    char** error);
int32_t aven_core_workspace_finish_tab_close_in_window(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle child,
    const char* tab_id,
    const char* page_id,
    const char* token,
    int32_t allowed,
    char** error);

// Use only when the host has confirmed there is no live page or pending
// creation for this tab anywhere in the app. remove_pin=0 archives an
// ordinary tab or resets a pin. remove_pin=1 accepts only a pin and archives
// its saved destination. Returns AvenCoreWorkspaceStatus.
int32_t aven_core_regular_window_close_unloaded_tab(
    AvenCoreRegularWindowHandle child,
    const char* tab_id,
    int32_t remove_pin,
    char** error);

typedef void (*AvenCoreArchiveVisitor)(void* context,
                                       const char* archive_id,
                                       const char* title,
                                       const char* host,
                                       const char* profile_id,
                                       double closed_at,
                                       int32_t restorable);

// Device bits: 1 camera, 2 microphone. Query only the calling window's
// retained pages. Out strings are borrowed through this synchronous visit.
// Revisit on every action and require the same ticket before touching a page.
typedef int32_t (*AvenCoreDeviceCaptureQuery)(void* context,
                                              const char* tab,
                                              const char** document,
                                              const char** url);
typedef void (*AvenCoreDeviceCaptureVisitor)(void* context,
                                             const char* tab,
                                             uint64_t ticket,
                                             const char* title,
                                             const char* host,
                                             const char* devices,
                                             int32_t bits);
// Window-local sidebar positions. Create and destroy on the UI thread.
// Save only a mounted, restored list. Restore reads without consuming it.
void* aven_core_sidebar_scroll_create(void);
void aven_core_sidebar_scroll_destroy(void* handle);
void aven_core_sidebar_scroll_save(void* handle,
                                   const char* space,
                                   double offset);
double aven_core_sidebar_scroll_restore(void* handle,
                                        const char* space,
                                        double maximum);

// Popover kinds: 0 absent, 1 hover, 2 click, 3 priority.
// Returns a mask of 1 takes precedence, 2 consumes outside press, 4 handles
// Escape.
int32_t aven_core_popover_policy(int32_t candidate,
                                 int32_t current,
                                 int32_t composing);
// Window (width, height), anchor (x, y, width, height), panel (width, height).
// Returns 1 and overwrites slots 0..3 with the frame. Edges start at 0 in
// leading, trailing, top, bottom order.
int32_t aven_core_popover_frame(int32_t edge, double* values, int32_t count);

// Zero means visible. A nonzero value belongs to the same live document.
int32_t aven_core_media_dismissal(int32_t previous,
                                  int32_t available,
                                  int32_t playing,
                                  int32_t dismiss);
int32_t aven_core_workspace_visit_device_captures(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle child,
    void* context,
    AvenCoreDeviceCaptureQuery query,
    AvenCoreDeviceCaptureVisitor visitor);

// Most recently archived first. Null or empty query shows all matches. Null
// or empty profile ID includes every profile. Timestamp is Unix seconds.
// Strings are borrowed for the callback. Call on the owning UI thread and
// do not mutate or close the workspace from the visitor.
int32_t aven_core_workspace_visit_archive(AvenCoreWorkspaceHandle workspace,
                                          const char* query,
                                          const char* profile_id,
                                          void* context,
                                          AvenCoreArchiveVisitor visitor);

// Read-only context preflight. On success returns the original HTTP(S) URL
// and writes the required profile UUID. The host validates the address and
// prepares that native context before committing. Free both strings with
// aven_core_dispose_string.
char* aven_core_workspace_prepare_archive_restore(
    AvenCoreWorkspaceHandle workspace,
    const char* archive_id,
    char** profile_id,
    int32_t* status);

// Revalidates the archive ID, URL policy and actual ready profile, then
// consumes the record and selects a fresh tab UUID in one save. A rejected
// action leaves the record intact. Free the returned UUID or error with
// aven_core_dispose_string.
char* aven_core_workspace_restore_archived_tab(
    AvenCoreWorkspaceHandle workspace,
    const char* archive_id,
    const char* ready_profile_id,
    int32_t* status,
    char** error);

// Optional successor. A null child selects in the primary; a child must belong
// to this workspace. Uses the same save transaction and restore validation.
char* aven_core_workspace_restore_archived_tab_in_window(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle child,
    const char* archive_id,
    const char* ready_profile_id,
    int32_t* status,
    char** error);

enum AvenCoreBrowserPreference {
  AVEN_BROWSER_PREF_SHOW_FULL_URL = 0,
  AVEN_BROWSER_PREF_QUICK_VIEW_SHIFT_CLICK,
  AVEN_BROWSER_PREF_RESTORE_SESSION = 2,
  AVEN_BROWSER_PREF_WARN_BEFORE_QUITTING = 3,
  AVEN_BROWSER_PREF_AUTOMATIC_APP_UPDATES = 4,
  AVEN_BROWSER_PREF_TRANSPARENT_WEB_CONTENT = 5,
  AVEN_BROWSER_PREF_AUTOMATIC_SITE_STYLE_UPDATES = 6,
  AVEN_BROWSER_PREF_BLOCK_ADS = 7,
  AVEN_BROWSER_PREF_BLOCK_TRACKERS = 8,
  AVEN_BROWSER_PREF_QUICK_VIEW_PINNED_LINKS = 9,
  AVEN_BROWSER_PREF_EXTERNAL_LINKS_IN_GLANCE = 10,
};

// Browser-wide preferences. Use values 0 and 1. On success, get writes the
// effective value, including the default for a key absent from saved data.
// Set saves an effective change atomically. Both return
// AvenCoreWorkspaceStatus. On failure, release a returned error with
// aven_core_dispose_string.
int32_t aven_core_workspace_get_browser_preference(
    AvenCoreWorkspaceHandle workspace,
    int32_t key,
    int32_t* value);
int32_t aven_core_workspace_set_browser_preference(
    AvenCoreWorkspaceHandle workspace,
    int32_t key,
    int32_t value,
    char** error);

// Optional updater protocol decoder: current=1, available=2, ready=3,
// error=0. Every string is borrowed for the single synchronous sink call.
// A nonempty expected_version requires a matching, unexpired ready response.
// Invalid pointers/counts call no sink; malformed responses call one error
// sink.
typedef void (*AvenCoreBrowserUpdateSink)(void*,
                                          int32_t kind,
                                          const char* version,
                                          const char* notes,
                                          int64_t size,
                                          double expires,
                                          const char* error);
int32_t aven_core_browser_update_parse_event(const uint8_t* bytes,
                                             size_t count,
                                             const char* expected_version,
                                             void* context,
                                             AvenCoreBrowserUpdateSink sink);

// Installed-release layout, borrowed per call. Kinds 0...7 are title,
// paragraph, section, heading, bullet, callout, code and HTTPS action.
typedef void (*AvenCoreReleaseSink)(void*, int32_t, const char*, const char*);
int32_t aven_core_browser_update_installed(const uint8_t* bytes,
                                           size_t count,
                                           const char* version,
                                           void* context,
                                           AvenCoreReleaseSink sink);

typedef void* AvenCoreRecentTabsHandle;

// One held recency snapshot. Open applies the initial forward/backward step.
// Call on the owning UI thread. Close cancels without a Workspace write.
AvenCoreRecentTabsHandle aven_core_recent_tabs_open(
    AvenCoreWorkspaceHandle workspace,
    int32_t backward);
void aven_core_recent_tabs_close(AvenCoreRecentTabsHandle session);
int32_t aven_core_recent_tabs_advance(AvenCoreRecentTabsHandle session,
                                      int32_t backward);
// Pass null or empty to choose the highlighted item. An explicit ID must be
// present in the held snapshot and still exist. The owned result is a tab
// UUID. The host preflights profile/view and applies selection separately.
char* aven_core_recent_tabs_choice(AvenCoreRecentTabsHandle session,
                                   const char* tab_id);
// Remove a row only after the host's approved close has committed. A reset
// pin can remain in Workspace while leaving the held snapshot.
int32_t aven_core_recent_tabs_remove_closed_tab(
    AvenCoreRecentTabsHandle session,
    const char* tab_id);
typedef void (*AvenCoreRecentTabsVisitor)(void* context,
                                          const char* tab_id,
                                          const char* space_id,
                                          const char* profile_id,
                                          const char* title,
                                          const char* space_title,
                                          int32_t highlighted);
// Row strings are borrowed. Do not mutate or close the session in the callback.
void aven_core_recent_tabs_visit(AvenCoreRecentTabsHandle session,
                                 void* context,
                                 AvenCoreRecentTabsVisitor visitor);

// Scoped constructors preserve the primary six-function API above.
AvenCoreRecentTabsHandle aven_core_regular_window_recent_tabs_open(
    AvenCoreRegularWindowHandle window,
    int32_t backward);
AvenCoreRecentTabsHandle aven_core_private_window_recent_tabs_open(
    AvenCorePrivateWindowHandle window,
    int32_t backward);
// Action values match RecentTabsAction: forward0, backward1, cancel3, close5.
// Keys/modifiers use ShortcutBinding's persisted encoding; held excludes Shift.
// held_modifiers is zero before opening, otherwise the initiating hold mask.
// Dismiss variants include that hold only when no effective command claims it.
typedef void (*AvenCoreRecentTabsShortcutVisitor)(void* context,
                                                  int32_t action,
                                                  const char* key,
                                                  uint64_t modifiers,
                                                  uint64_t held_modifiers);
void aven_core_recent_tabs_visit_shortcuts(
    AvenCoreWorkspaceHandle workspace,
    uint64_t held_modifiers,
    void* context,
    AvenCoreRecentTabsShortcutVisitor visitor);

// Strings are non-null UTF-8 borrowed for the callback only. Do not mutate or
// close a handle from its visitor. IDs are UUIDs or empty for structural rows.
// TAB rows include all tabs in every Space; their container is the owning
// Space and their selection is local to that Space. Essential/pin/folder/tab
// rows describe only the active sidebar and intentionally reuse those IDs.
typedef void (*AvenCoreWorkspaceVisitor)(void* context,
                                         int32_t kind,
                                         const char* id,
                                         const char* container_id,
                                         const char* profile_id,
                                         const char* title,
                                         const char* url,
                                         const char* icon,
                                         uint32_t flags);
void aven_core_workspace_visit(AvenCoreWorkspaceHandle workspace,
                               void* context,
                               AvenCoreWorkspaceVisitor visitor);

// Optional Spaces Manager projection with live pins in accessible columns.
int32_t aven_core_workspace_visit_spaces_manager_with_pages(
    AvenCoreWorkspaceHandle,
    AvenCoreRegularWindowHandle,
    void*,
    AvenCoreSpacesManagerColumnVisitor,
    AvenCoreSpacesManagerRowVisitor,
    AvenCoreSpacesManagerProfileVisitor,
    AvenCoreSpacesManagerSplitVisitor,
    uint64_t* workspace_revision,
    uint64_t* rows_revision,
    void* pages,
    AvenCoreTabLoaded loaded);

// One live tab's override (-1 automatic, 0 off, 1 on). Returns -1 for
// unavailable addresses and 0 or 1 for the effective visibility.
int32_t aven_core_developer_mode(const char* address, int32_t setting);

// Create a ticket for the selected, displayed web pane. Tab and profile are
// UUIDs, page is a nonzero live page identity and url is the committed URL.
// Supply the current pane again before consuming asynchronous results. Destroy
// each successful ticket once, after its last use.
void* aven_core_capture_create(const char* tab,
                               uint64_t page,
                               const char* profile,
                               const char* url,
                               int32_t developer,
                               int32_t library,
                               int32_t reader);
int32_t aven_core_capture_matches(const void* ticket,
                                  const char* tab,
                                  uint64_t page,
                                  const char* profile,
                                  const char* url,
                                  int32_t developer,
                                  int32_t library,
                                  int32_t reader);
void aven_core_capture_destroy(void* ticket);

// Unit coordinates use the visible web viewport's top-left origin.
int32_t aven_core_capture_valid_point(double x, double y);
int32_t aven_core_capture_valid_rect(double x,
                                     double y,
                                     double width,
                                     double height);
// Pointer inputs are local DIPs. Finite endpoints clamp to the viewport.
// Returns 1 on success, 0 on failure.
int32_t aven_core_capture_point(double width,
                                double height,
                                double x,
                                double y,
                                double* unit_x,
                                double* unit_y);
// Pass dragging = 1 once this gesture has begun dragging. Returns -1 on
// failure, 0 for a click, 1 for a drag too small to capture, 2 for a valid
// drag. Only positive results write the normalized rectangle.
int32_t aven_core_capture_drag(double width,
                               double height,
                               double start_x,
                               double start_y,
                               double end_x,
                               double end_y,
                               int32_t dragging,
                               double* unit_x,
                               double* unit_y,
                               double* unit_width,
                               double* unit_height);

// Optional paired projections. Both borrow the same type of live-page
// predicate synchronously, without retaining the host or changing disclosure.
// The sidebar visitor emits ordinary workspace rows with open folder pins.
void aven_core_workspace_visit_sidebar(AvenCoreWorkspaceHandle workspace,
                                       AvenCoreRegularWindowHandle child,
                                       void* pages,
                                       AvenCoreTabLoaded loaded,
                                       void* context,
                                       AvenCoreWorkspaceVisitor visitor);
char* aven_core_workspace_sidebar_shortcut_intent(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle child,
    const char* command,
    const char* selected,
    int32_t context_flags,
    int32_t library,
    void* pages,
    AvenCoreTabLoaded loaded);

// Optional folder snapshot. The exact registered regular owner must still have
// expected_space/profile selected. Query never saves, selects, expands rows or
// loads pages. Success emits one FOLDER header, then standalone FOLDER_TAB
// members in saved order, even when collapsed; split members are excluded.
// Header container/profile are Space/Space Profile; child container/profile are
// Folder/resolved tab Profile, including legitimate Website Profile bindings.
// Strings are borrowed synchronously. has_visited is 0 or 1; visited_seconds is
// finite Unix epoch seconds when present, otherwise 0. Header has no visit
// time. Do not mutate/release a handle in the visitor. Failures emit nothing
// and zero both revisions; success with only a header denotes an empty folder.
// Workspace and requester-row revisions are separate opaque freshness values
// (0 can be valid); both must be supplied to the folder writer.
typedef void (*AvenCoreFolderVisitor)(void* context,
                                      int32_t kind,
                                      const char* id,
                                      const char* container_id,
                                      const char* profile_id,
                                      const char* title,
                                      const char* url,
                                      const char* icon,
                                      uint32_t flags,
                                      int32_t has_visited,
                                      double visited_seconds);
int32_t aven_core_workspace_visit_folder_in_window(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle child,
    const char* expected_space,
    const char* expected_space_profile,
    const char* folder,
    uint64_t* workspace_revision,
    uint64_t* requester_rows_revision,
    void* context,
    AvenCoreFolderVisitor visitor);

int32_t aven_core_workspace_visit_manager_folder(
    AvenCoreWorkspaceHandle,
    AvenCoreRegularWindowHandle,
    const char* space_id,
    const char* profile_id,
    const char* folder_id,
    uint64_t* workspace_revision,
    uint64_t* rows_revision,
    void*,
    AvenCoreFolderVisitor);

enum AvenCoreFolderEdit {
  AVEN_FOLDER_RENAME = 0,
  AVEN_FOLDER_SET_ICON = 1,
  AVEN_FOLDER_REMOVE_KEEP_PINS = 2,
};
// Same owner/Space/Profile/folder plus both exact snapshot revisions. Rename
// trims a nonempty name; icon is one Swift Character; remove requires empty
// value and clears folder membership while retaining pins/tab identities/order.
// Uses the existing atomic Workspace save; failure leaves saved and in-memory
// state. Nil child is primary; nonnil must belong to this exact Workspace.
// Absent optional symbols disable folder preview/edit, leaving legacy APIs
// intact.
int32_t aven_core_workspace_edit_folder_in_window(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle child,
    const char* expected_space,
    const char* expected_space_profile,
    const char* folder,
    uint64_t expected_workspace_revision,
    uint64_t expected_requester_rows_revision,
    enum AvenCoreFolderEdit operation,
    const char* value,
    char** error);

// Optional read-only placement destinations for the exact current Space.
// Returns AvenCoreWorkspaceStatus and emits FOLDER rows in saved order even
// when the pinned section is collapsed. Nil child is actual primary; nonnil
// must be registered to this Workspace. Strings are borrowed synchronously;
// the visitor must not mutate or release its owner or child. Query + writer
// together form the complete optional placement capability.
int32_t aven_core_workspace_visit_placement_folders_in_window(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle child,
    const char* expected_space,
    void* context,
    AvenCoreWorkspaceVisitor visitor);

// Same row vocabulary as the primary visitor, using this child's own Space
// and tab selections. Call on its UI thread. The callback must not mutate or
// release the child or Workspace.
void aven_core_regular_window_visit(AvenCoreRegularWindowHandle child,
                                    void* context,
                                    AvenCoreWorkspaceVisitor visitor);
// Visits only temporary private rows. Projected profile UUIDs are ephemeral.
// Do not mutate or release the window or its owner from the visitor.
void aven_core_private_window_visit(AvenCorePrivateWindowHandle window,
                                    void* context,
                                    AvenCoreWorkspaceVisitor visitor);

enum AvenCoreSplitLayout {
  AVEN_SPLIT_SIDE_BY_SIDE = 0,
  AVEN_SPLIT_STACKED,
  AVEN_SPLIT_COLUMNS,
  AVEN_SPLIT_LEADING_COLUMN,
  AVEN_SPLIT_TRAILING_COLUMN,
  AVEN_SPLIT_TOP_ROW,
  AVEN_SPLIT_BOTTOM_ROW,
  AVEN_SPLIT_GRID,
};

// Visits every group in the active Space, one callback per pane in its saved
// order. IDs are borrowed UTF-8 UUIDs. The selected tab is empty for an
// inactive group. Join pane IDs with TAB rows and anchor IDs with REGULAR rows.
// Call on the owning UI thread and do not mutate or close from the visitor.
typedef void (*AvenCoreWorkspaceSplitVisitor)(void* context,
                                              const char* group_id,
                                              const char* anchor_id,
                                              int32_t layout,
                                              const char* selected_tab_id,
                                              const char* pane_id,
                                              int32_t pane_index);
void aven_core_workspace_visit_splits(AvenCoreWorkspaceHandle workspace,
                                      void* context,
                                      AvenCoreWorkspaceSplitVisitor visitor);

// Split rows are read-only and use the child's active Space and pane focus.
void aven_core_regular_window_visit_splits(
    AvenCoreRegularWindowHandle child,
    void* context,
    AvenCoreWorkspaceSplitVisitor visitor);

enum AvenCoreNavigationProfileDecision {
  AVEN_NAVIGATION_PROFILE_INVALID = 0,
  AVEN_NAVIGATION_PROFILE_ALLOWED = 1,
  AVEN_NAVIGATION_PROFILE_MISMATCH = 2,
};

// Read-only UI-thread preflight for an HTTP(S) main-frame request, including a
// redirect. Pass the actual Chromium context's profile UUID. A null or empty
// tab ID means a new tab in the active Space. Existing tabs use their effective
// stored profile regardless of the active Space. Allow requests only on
// ALLOWED.
int32_t aven_core_workspace_check_navigation_profile(
    AvenCoreWorkspaceHandle workspace,
    const char* url,
    const char* context_profile_id,
    const char* tab_id);

// Resolve the saved tab's effective profile before creating its native page.
// Null ready_profile is read-only. Commit with that loaded profile immediately
// before installing the page; URL/profile/rule/protection are revalidated.
// The host must exclude existing pages, pending creates and other window
// owners. Returns an allocated profile UUID on success; old ABI consumers are
// unchanged.
char* aven_core_workspace_restore_page_profile(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle window,
    const char* tab_id,
    const char* space_id,
    const char* expected_profile_id,
    const char* expected_url,
    const char* ready_profile,
    int32_t* status,
    char** error);

// Null tab uses this child's active Space. An existing tab uses its actual
// effective profile and can still be loaded while in the background.
int32_t aven_core_regular_window_check_navigation_profile(
    AvenCoreRegularWindowHandle child,
    const char* url,
    const char* context_profile_id,
    const char* tab_id);

// Read-only candidate for a blocked HTTP(S) web link. Null window means
// primary. The source must belong to the supplied Space, active in that
// window, and match its saved URL and actual regular Chromium profile.
// Returns the currently assigned target profile UUID on success. The host
// validates the exact source page/document, safe replay and actual context.
char* aven_core_workspace_prepare_profile_replacement(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle window,
    const char* source_tab_uuid,
    const char* source_space_uuid,
    const char* source_profile_uuid,
    const char* expected_source_url,
    const char* destination_url,
    int32_t* status);

// Only after the host has the exact target context and source unload approval.
// Rechecks current routing and saves once, replacing the tab in place with a
// fresh UUID. Failure does not authorize retiring the source. The target row
// keeps pending web intent through ordinary UPDATE_TAB.
// Free returned UUIDs and errors with aven_core_dispose_string.
char* aven_core_workspace_commit_profile_replacement(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle window,
    const char* source_tab_uuid,
    const char* source_space_uuid,
    const char* source_profile_uuid,
    const char* expected_source_url,
    const char* destination_url,
    const char* verified_target_profile_uuid,
    int32_t* status,
    char** error);

// Call only for the exact new native page and a successful, non-error,
// different-document primary main-frame commit in the supplied actual context.
// The tab must still belong to the owning Space with its original saved
// pending URL. The initiating window can now have another Space selected. Null
// window means primary. The latest profile rule must permit the committed URL.
// Clears the pending flag and saves the committed URL and optional title once.
// Returns AvenCoreWorkspaceStatus and an owned error on failure. Release the
// error with aven_core_dispose_string.
int32_t aven_core_workspace_acknowledge_profile_replacement(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle window,
    const char* tab_uuid,
    const char* owning_space_uuid,
    const char* actual_profile_uuid,
    const char* expected_pending_url,
    const char* committed_url,
    const char* title,
    char** error);

enum AvenCoreLinkPresentationDecision {
  AVEN_LINK_PRESENTATION_NONE = 0,
  AVEN_LINK_PRESENTATION_QUICK_VIEW,
  AVEN_LINK_PRESENTATION_GLANCE,
  AVEN_LINK_PRESENTATION_PROFILE_MISMATCH,
};

enum AvenCoreLinkPresentationFlags {
  AVEN_LINK_SHIFT_ONLY = 1u << 0,
  AVEN_LINK_NO_MODIFIERS = 1u << 1,
  AVEN_LINK_OPENS_NEW_PAGE = 1u << 2,
  AVEN_LINK_FROM_CONTEXT_MENU = 1u << 3,
  AVEN_LINK_GLANCE_CHORD = 1u << 4,
};

// Read-only decision for a native link gesture from a visible tab, including
// a split pane. Use the actual source Chromium context UUID. PROFILE_MISMATCH
// denies the auxiliary request in that context. The host verifies event
// provenance and guards all main-frame requests, including redirects.
int32_t aven_core_workspace_resolve_link_presentation(
    AvenCoreWorkspaceHandle workspace,
    const char* url,
    const char* source_tab_uuid,
    const char* context_profile_uuid,
    uint32_t flags);

// Quick View is session-only. Revalidates link policy and reserves one preview
// for a fresh native page-instance UUID. The host creates the live view.
// Release a returned preview UUID or close token with aven_core_dispose_string.
char* aven_core_workspace_begin_quick_view(AvenCoreWorkspaceHandle workspace,
                                           const char* url,
                                           const char* source_tab_uuid,
                                           const char* context_profile_uuid,
                                           uint32_t flags,
                                           const char* page_instance_uuid);
char* aven_core_workspace_request_quick_view_close(
    AvenCoreWorkspaceHandle workspace,
    const char* preview_uuid,
    const char* page_instance_uuid);
// Pass 0 for an engine veto and 1 only after the matching native page closes.
// Returns 1 if the exact pending token was resolved, including a valid veto.
int32_t aven_core_workspace_finish_quick_view_close(
    AvenCoreWorkspaceHandle workspace,
    const char* preview_uuid,
    const char* page_instance_uuid,
    const char* close_token,
    int32_t closed);
// Use only after failed creation or confirmed native teardown. A pending
// close must resolve through finish_quick_view_close.
int32_t aven_core_workspace_discard_quick_view(
    AvenCoreWorkspaceHandle workspace,
    const char* preview_uuid,
    const char* page_instance_uuid);

// Adopts the live Quick View into the current compatible destination. Call
// on the owning UI thread with the exact live page instance, its actual
// Chromium profile, and its committed main-frame URL and title. The host must
// prepare to remount the same view before calling. On success, reparent it
// without unloading or navigating. The returned tab UUID is the preview UUID.
// Failure keeps the preview and Workspace intact. Free the returned UUID or
// error with aven_core_dispose_string.
char* aven_core_workspace_promote_quick_view(AvenCoreWorkspaceHandle workspace,
                                             const char* preview_uuid,
                                             const char* page_instance_uuid,
                                             const char* context_profile_uuid,
                                             const char* committed_url,
                                             const char* title,
                                             int32_t* status,
                                             char** error);

// Owner-scoped successors. Null window means primary; a nonnull borrowed
// regular window must belong to workspace and remain alive during the call.
// Each window has its own preview. Return/status/string ownership and native
// consent/remount requirements match the primary functions above. Invalid
// owners never fall back to primary. Native source-page ownership is checked
// by the host; distinct windows may refer to the same source tab UUID.
int32_t aven_core_workspace_resolve_link_presentation_in_window(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle window,
    const char* url,
    const char* source_tab_uuid,
    const char* context_profile_uuid,
    uint32_t flags);
char* aven_core_workspace_begin_quick_view_in_window(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle window,
    const char* url,
    const char* source_tab_uuid,
    const char* context_profile_uuid,
    uint32_t flags,
    const char* page_instance_uuid);
char* aven_core_workspace_request_quick_view_close_in_window(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle window,
    const char* preview_uuid,
    const char* page_instance_uuid);
int32_t aven_core_workspace_finish_quick_view_close_in_window(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle window,
    const char* preview_uuid,
    const char* page_instance_uuid,
    const char* close_token,
    int32_t closed);
int32_t aven_core_workspace_discard_quick_view_in_window(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle window,
    const char* preview_uuid,
    const char* page_instance_uuid);
char* aven_core_workspace_promote_quick_view_in_window(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle window,
    const char* preview_uuid,
    const char* page_instance_uuid,
    const char* context_profile_uuid,
    const char* committed_url,
    const char* title,
    int32_t* status,
    char** error);

// Reserve one blank, in-memory Glance per regular window. Null source means
// primary. Use the initiating Space's verified regular Chromium profile and a
// fresh page UUID. Creates no browser or tab and starts no request. Keep the
// parent alive or report native terminal before releasing it. A detached
// Glance can settle close/discard, but cannot navigate. Park retains the
// parent. Call these APIs on the owning UI thread outside visitors. Free
// returned strings with aven_core_dispose_string.
char* aven_core_workspace_begin_glance(AvenCoreWorkspaceHandle workspace,
                                       AvenCoreRegularWindowHandle source,
                                       const char* context_profile_uuid,
                                       const char* page_instance_uuid);
// Resolve explicit address-field input using this profile's configured search.
// Result is an AvenCoreNavigationKind and optional HTTP(S) URL. Hosts still
// must allow each exact main-frame request or redirect through the check below.
char* aven_core_workspace_resolve_glance_input(
    AvenCoreWorkspaceHandle workspace,
    const char* glance_uuid,
    const char* page_instance_uuid,
    const char* context_profile_uuid,
    const char* input,
    int32_t* kind);
// Returns AvenCoreNavigationProfileDecision. Pass the actual profile of the
// page's Chromium context. This permits no route to a different profile.
int32_t aven_core_workspace_check_glance_navigation(
    AvenCoreWorkspaceHandle workspace,
    const char* glance_uuid,
    const char* page_instance_uuid,
    const char* context_profile_uuid,
    const char* url);
char* aven_core_workspace_request_glance_close(
    AvenCoreWorkspaceHandle workspace,
    const char* glance_uuid,
    const char* page_instance_uuid);
// Pass closed=0 for veto/cancel, or closed=1 only after the exact native page
// closes. An approval to begin unload is insufficient to report closed=1.
int32_t aven_core_workspace_finish_glance_close(
    AvenCoreWorkspaceHandle workspace,
    const char* glance_uuid,
    const char* page_instance_uuid,
    const char* close_token,
    int32_t closed);
// Use only for exact failed creation or confirmed teardown without a pending
// close. Readiness, loss of focus and renderer hangs do not authorize discard.
int32_t aven_core_workspace_discard_glance(AvenCoreWorkspaceHandle workspace,
                                           const char* glance_uuid,
                                           const char* page_instance_uuid);

// Independent transient Glance entry. Unlike the six legacy pilot functions'
// sessions, this mode keeps canonical Workspace/profile authority after the
// origin retires. The source must be this workspace's registered regular owner
// (null means primary), checked without dereferencing an unregistered handle.
// Independent entries permit multiple blank/populated sessions per origin.
// Legacy pilot creation stays one-session-per-origin. Page UUIDs never repeat.
// Native MUST strongly retain the Workspace and actual regular Chromium profile
// for the session lifetime; no HWND or retired origin handle supplies
// authority. Resolve/check/close/discard use the existing functions above with
// this ID.
char* aven_core_workspace_begin_glance_session(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle source,
    const char* context_profile_uuid,
    const char* page_instance_uuid);

// Optional blank entry from an existing OPEN INDEPENDENT Glance. Authenticate
// the exact source session/page/actual fixed profile against current canonical
// Workspace state. The registered regular origin may already have retired;
// its UUID remains advisory metadata only. The primary's selected Space/profile
// is not used as this source's profile. Uses shared auxiliaryOpen(nil, fixed
// profile), creates no ordinary tab/save/request and changes no selection or
// revision. A closing/legacy/foreign/stale source, deleted/wrong profile,
// visitor reentry or ever-used new page UUID refuses without burning a fresh
// page UUID. Return a copied new session UUID; dispose with dispose_string.
char* aven_core_workspace_begin_glance_from_glance(
    AvenCoreWorkspaceHandle workspace,
    const char* source_glance_uuid,
    const char* source_page_uuid,
    const char* actual_context_profile_uuid,
    const char* new_page_uuid);

enum AvenCoreGlanceShortcutAction {
  AVEN_GLANCE_NEW = 0,
  AVEN_GLANCE_LOCATION,
  AVEN_GLANCE_BACK,
  AVEN_GLANCE_FORWARD,
  AVEN_GLANCE_RELOAD,
  AVEN_GLANCE_FORCE_RELOAD,
  AVEN_GLANCE_STOP,
  AVEN_GLANCE_CLOSE,
  AVEN_GLANCE_DISMISS,
  AVEN_GLANCE_PROMOTE,
};
// Pure effective Windows bindings for the Glance command context only. Main
// Open File has no route here, so its Ctrl+O does not suppress context
// promotion. Fixed, noncustomizable local Ctrl+O is emitted as PROMOTE unless
// an effective Glance-applicable catalog command claims it.
// Custom/disabled/conflicting catalog commands use ShortcutCatalog, not client
// key constants. Keys/modifier bits use ShortcutBinding encoding; strings are
// borrowed only during visitor. Reentrant mutation or a recursive visit
// refuses. No input/IME/OS key decision, save, profile loading, selection or
// revision change occurs here.
typedef void (*AvenCoreGlanceShortcutVisitor)(void* context,
                                              int32_t action,
                                              const char* key,
                                              uint64_t modifiers);
void aven_core_workspace_visit_glance_shortcuts(
    AvenCoreWorkspaceHandle workspace,
    void* context,
    AvenCoreGlanceShortcutVisitor visitor);

// Optional transient Glance promotion capability: require all three functions.
// These are client observations, not Core validation of a Chromium document.
// On the owning UI thread, invalidate with ready=0 and null URL/title BEFORE
// every observed main-document transition, including same-URL
// reload/replacement. Use ready=1 only for the exact live, completed, committed
// HTTP(S) document with no pending navigation/unload. Pass its actual
// registered Chromium profile. Every accepted update advances the Core
// navigation revision, even for equal URL/title. Overflow refuses without
// wrapping. Failed updates change nothing.
int32_t aven_core_workspace_update_glance_page(
    AvenCoreWorkspaceHandle workspace,
    const char* glance_uuid,
    const char* page_instance_uuid,
    const char* context_profile_uuid,
    const char* committed_url,
    const char* title,
    int32_t ready);

// Pure preflight for a chosen destination Space: no save, selection, session or
// revision changes. Null destination means primary; nonnull must be an exact
// registered regular destination in this Workspace. An independent session may
// choose another owner after its origin retires; a legacy pilot stays bound to
// its original owner. Never pass a retired origin as a destination. Returns an
// owned committed URL and writes the current revisions, or null and zero
// revisions on refusal. All three revision outputs are required. Free URL/error
// with aven_core_dispose_string. Cross-profile promotion is unsupported in this
// capability; Website Profile assignment, rather than only the Space profile,
// determines the destination.
char* aven_core_workspace_prepare_glance_promotion(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle destination,
    const char* glance_uuid,
    const char* page_instance_uuid,
    const char* context_profile_uuid,
    const char* destination_space_uuid,
    uint64_t* workspace_revision,
    uint64_t* rows_revision,
    uint64_t* navigation_revision,
    int32_t* status,
    char** error);

// Retain the same chosen destination owner/Space between prepare and commit.
// Revalidate the exact prepared tuple/URL/revisions after reversibly staging
// the native transfer. The client must recheck the actual document, profile,
// URL, title and no pending navigation/unload before prepare, staging and
// commit. One atomic save adopts the existing Glance UUID and selects it only
// in its requesting regular owner. Failure preserves the transient session, all
// owner snapshots and the previous file; the same preparation may retry if
// unchanged. Success retires the Core transient and returns its owned UUID.
// Native code retains that ID and the SAME WebContents for remount/finish
// retry, with no second commit/save, unload or new request. Repeated Core
// commit refuses. This adds no durable Glance, archive/restore, link routing,
// permission or nested Quick View support. Existing six pilot functions retain
// their ABI.
char* aven_core_workspace_commit_glance_promotion(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle destination,
    const char* glance_uuid,
    const char* page_instance_uuid,
    const char* context_profile_uuid,
    const char* destination_space_uuid,
    const char* prepared_committed_url,
    uint64_t workspace_revision,
    uint64_t rows_revision,
    uint64_t navigation_revision,
    int32_t* status,
    char** error);

enum AvenCoreNavigationShortcut {
  AVEN_SHORTCUT_NEXT_TAB = 0,
  AVEN_SHORTCUT_PREVIOUS_TAB,
  AVEN_SHORTCUT_LAST_TAB,
  AVEN_SHORTCUT_NUMBERED_TAB,
  AVEN_SHORTCUT_NEXT_SPACE,
  AVEN_SHORTCUT_PREVIOUS_SPACE,
  AVEN_SHORTCUT_NUMBERED_SPACE,
};

enum AvenCoreNavigationShortcutTarget {
  AVEN_SHORTCUT_TARGET_NONE = 0,
  AVEN_SHORTCUT_TARGET_TAB,
  AVEN_SHORTCUT_TARGET_SPACE,
};

// Read-only UI-thread shortcut decision. Numbered ordinals are one-based;
// other shortcuts use zero. Set closing during native unload or window close.
// Null means unavailable. Release a returned UUID with
// aven_core_dispose_string. Apply SELECT_TAB or SELECT_SPACE, then route native
// focus when requested.
char* aven_core_workspace_resolve_navigation_shortcut(
    AvenCoreWorkspaceHandle workspace,
    int32_t kind,
    int32_t ordinal,
    int32_t closing,
    int32_t* target,
    int32_t* focus);

// Optional owner-aware successor. Null child resolves the primary; a child must
// be live and registered with this workspace. Same ordinals, outputs,
// ownership, UI-thread and closing contract as the original primary-only export
// above.
char* aven_core_workspace_resolve_navigation_shortcut_in_window(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle child,
    int32_t kind,
    int32_t ordinal,
    int32_t closing,
    int32_t* target,
    int32_t* focus);

// Synchronous operation. A returned UUID and any error are owned strings.
// A null UUID with status OK means the operation did not create an identity.
// The caller confirms page unload before issuing CLOSE_TAB.
// ADD_SPACE: id optional profile UUID, value name. ADD_PROFILE: value name,
// creates an unassigned profile. ADD_TAB: value URL, argument optional title,
// rejects a different-profile destination. ADD_FOLDER: value name in the
// selected Space.
// SELECT_SPACE, SELECT_TAB, CLOSE_TAB, TOGGLE_FOLDER, PIN_TAB, UNPIN_TAB,
// MAKE_ESSENTIAL, RETURN_TO_PINNED_URL: id identifies the target.
// UPDATE_TAB: id tab UUID, value committed URL (empty leaves URL unchanged),
// argument title (empty leaves title unchanged). Use the committed main-frame
// URL, never provisional input. A different-profile target is unsupported.
// MOVE_TAB_TO_FOLDER: id tab UUID, value folder UUID in its current Space.
// RENAME_TAB: id tab UUID, value name. TOGGLE_PINS uses the selected Space.
// SET_SIDEBAR_VISIBLE/POSITION: value true/false or left/right.
// ADD_TAB_TO_SPLIT: id standalone candidate, value anchor UUID (empty uses
// selected tab), argument optional Swift SplitLayout string. Both tabs must
// be in the active Space. DETACH_SPLIT_PANE: id pane UUID, keeps its page.
// DISSOLVE_SPLIT: id group UUID. SET_SPLIT_LAYOUT: id group UUID, value Swift
// SplitLayout string with the same pane count. Layout names are sideBySide,
// stacked, columns, leadingColumn, trailingColumn, topRow, bottomRow, grid.
// OPEN_IN_SPLIT: id active-Space tab UUID. On the selected standalone tab,
// duplicates its page and keeps the original selected. Returns the new UUID
// on duplication, or the supplied UUID on selection or grouping.
// Leave unused fields null or empty.
char* aven_core_workspace_apply(AvenCoreWorkspaceHandle workspace,
                                int32_t action,
                                const char* id,
                                const char* value,
                                const char* argument,
                                int32_t* status,
                                char** error);

// Optional owner-scoped Split policy. Existing Action values and generic Apply
// allowlists remain unchanged. Use the complete pair with
// aven_core_command_open_split_in_window, never a child borrowed as primary.
enum AvenCoreSplitOperation {
  AVEN_SPLIT_OPEN = 0,
  AVEN_SPLIT_SET_LAYOUT,
  AVEN_SPLIT_MOVE_LEFT,
  AVEN_SPLIT_MOVE_RIGHT,
  AVEN_SPLIT_MOVE_UP,
  AVEN_SPLIT_MOVE_DOWN,
  AVEN_SPLIT_ROTATE,
  AVEN_SPLIT_DETACH,
  AVEN_SPLIT_DISSOLVE,
  // Commit only after every live member of the captured group has consented.
  AVEN_SPLIT_CLOSE_GROUP = 15,
};
enum AvenCoreSplitPhase { AVEN_SPLIT_VALIDATE = 0, AVEN_SPLIT_COMMIT };

// Pure effective Windows Split bindings. Actions are add0, left1, right2,
// up3, down4, rotate5 and unsplit6. Keys/modifiers use ShortcutBinding's
// persisted encoding. The visitor borrows strings and must not mutate handles.
typedef void (*AvenCoreSplitShortcutVisitor)(void* context,
                                             int32_t action,
                                             const char* key,
                                             uint64_t modifiers);
void aven_core_workspace_visit_split_shortcuts(
    AvenCoreWorkspaceHandle workspace,
    void* context,
    AvenCoreSplitShortcutVisitor visitor);
// UUID strings are strict UTF-8. layout is a Swift SplitLayout name only
// for SET_LAYOUT, otherwise empty). expected_selected is the requester's
// current selected tab. target is a same-Space tab for OPEN/DETACH, a group
// otherwise. VALIDATE writes both existing revisions, changes no session/file
// state and always returns null: it never promises an allocated copy ID. COMMIT
// requires those unchanged revisions and repeats guards before one atomic save.
// On success it returns the selected pane, or the new copy ID when OPEN
// duplicates the selected standalone tab while retaining original selection.
// Nil child is actual primary; nonnil must be registered to this workspace.
// Both revision pointers and status/error follow the existing
// caller-owned/owned-string rules.
char* aven_core_workspace_split_in_window(AvenCoreWorkspaceHandle workspace,
                                          AvenCoreRegularWindowHandle child,
                                          int32_t phase,
                                          int32_t operation,
                                          const char* expected_space,
                                          const char* expected_selected,
                                          const char* target,
                                          const char* layout,
                                          uint64_t* workspace_revision,
                                          uint64_t* rows_revision,
                                          int32_t* status,
                                          char** error);

// Optional ordered drop transaction. Reuses the Split validate/commit phases,
// owner, revisions and string ownership above. panes contains 2-4 unique UUIDs:
// exactly the current visible group plus at most the standalone moving tab.
// A preview changes no model, selection or file. One commit validates again,
// saves the complete ordered layout atomically and selects moving. It never
// absorbs a member of another group or creates a copy of the moving tab.
// Atomically detach one active Split member and place it in the Sidebar.
// placement: pins=0, essentials=1, folder=2, tabs=3, before=4, after=5,
// folder-first=6. Split-row anchors insert before/after the whole row.
// Private Split capability: generation-scoped, ephemeral state only. Commands
// 0...8 match the existing Split command enum;9 ordered drop,10/11 Sidebar
// before/after (order holds optional anchor), 12 append URL to active Split.
// Preparation only: 13 validates drag origins, 14 validates Add Split before
// the user has chosen a URL or a tab. Neither can be committed.
// 15 closes the exact ordered group after consent. 16 duplicates one member
// as a standalone private tab. 17 closes one member of the exact ordered
// group after consent. A successful group close may leave no selection.
void aven_core_private_window_visit_splits(
    AvenCorePrivateWindowHandle handle,
    const char* generation,
    void* context,
    AvenCoreWorkspaceSplitVisitor visitor);
char* aven_core_private_window_split(AvenCorePrivateWindowHandle handle,
                                     const char* generation,
                                     int32_t phase,
                                     int32_t operation,
                                     const char* selected,
                                     const char* target,
                                     const char* value,
                                     const char* const* order,
                                     size_t count,
                                     uint64_t* revision,
                                     int32_t* status,
                                     char** error);

char* aven_core_workspace_drop_split_tab_in_window(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle child,
    int32_t phase,
    const char* expected_space,
    const char* expected_selected,
    const char* moving,
    int32_t placement,
    const char* anchor,
    uint64_t* workspace_revision,
    uint64_t* rows_revision,
    int32_t* status,
    char** error);

char* aven_core_workspace_drop_split_in_window(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle child,
    int32_t phase,
    const char* expected_space,
    const char* expected_selected,
    const char* moving,
    const char* layout,
    const char* const* panes,
    size_t count,
    uint64_t* workspace_revision,
    uint64_t* rows_revision,
    int32_t* status,
    char** error);

// Optional primary Workspace capability. Creates a regular profile and its
// same-named empty Space in one save if expected_space_id is still selected.
// Selection stays with the existing Space. The host can load the new profile
// and select the returned Space using its existing selection flow. Free the
// returned Space UUID and any error with aven_core_dispose_string.
char* aven_core_workspace_create_profile_space(
    AvenCoreWorkspaceHandle workspace,
    const char* expected_space_id,
    const char* name,
    int32_t* status,
    char** error);

// Optional icon-aware variant with the same mutation and ownership contract.
// Null or blank means no icon. A nonblank UTF-8 icon must be one grapheme
// after trimming leading and trailing whitespace and newlines.
char* aven_core_workspace_create_profile_space_with_icon(
    AvenCoreWorkspaceHandle workspace,
    const char* expected_space_id,
    const char* name,
    const char* icon,
    int32_t* status,
    char** error);

// ADD_TAB uses the expected active Space UUID as id. UPDATE_TAB uses the
// original tab UUID and accepts an empty URL for a metadata-only update.
// Pass the actual initialized regular Chromium profile UUID. Only those two
// actions are accepted here. Select uses aven_core_regular_window_select.
// On ADD_TAB success, release the new UUID with aven_core_dispose_string.
char* aven_core_regular_window_apply(AvenCoreRegularWindowHandle child,
                                     int32_t action,
                                     const char* id,
                                     const char* url,
                                     const char* title,
                                     const char* context_profile_id,
                                     int32_t* status,
                                     char** error);

// Optional child creation. The selected Space and its profile must still match.
// ADD_FOLDER returns a Folder UUID and keeps selection. ADD_SPACE uses
// target_profile_id, returns a new selected Space UUID, and saves once.
// ADD_PROFILE creates a Profile and same-named empty Space atomically, returns
// the Space UUID and keeps selection. Load its Chromium profile before calling
// regular_window_select. icon is optional and only accepted for ADD_PROFILE.
// The caller owns result/error strings. Failure returns null with non-OK
// status.
char* aven_core_regular_window_create(AvenCoreRegularWindowHandle child,
                                      const char* expected_space_id,
                                      const char* expected_profile_id,
                                      int32_t action,
                                      const char* target_profile_id,
                                      const char* name,
                                      const char* icon,
                                      int32_t* status,
                                      char** error);

// Check the private generation and an HTTP(S) navigation for an existing
// private tab, or a new tab when tab_id is null. Returns the existing
// AvenCoreNavigationProfileDecision. The generation is a callback lifetime
// check. The native caller must independently verify the actual OTR context.
int32_t aven_core_private_window_check_navigation(
    AvenCorePrivateWindowHandle window,
    const char* generation,
    const char* url,
    const char* tab_id);

// Only ADD_TAB, SELECT_TAB, UPDATE_TAB, CLOSE_TAB and
// SET_SIDEBAR_VISIBLE/POSITION. CLOSE_TAB requires the exact live private tab
// UUID and the host's prior unload consent. It returns no string on success.
// ADD_TAB uses the private Space UUID as id and returns an owned tab UUID.
// UPDATE_TAB uses the private tab UUID and an empty value for metadata only.
// For sidebar changes use value and leave unused fields null or empty.
// Status uses AvenCoreWorkspaceStatus. Dispose the returned UUID or error.
char* aven_core_private_window_apply(AvenCorePrivateWindowHandle window,
                                     const char* generation,
                                     int32_t action,
                                     const char* id,
                                     const char* value,
                                     const char* argument,
                                     int32_t* status,
                                     char** error);

typedef void* AvenCoreCommandBarHandle;

enum AvenCoreCommandBarRowKind {
  AVEN_COMMAND_PROVIDER = 0,
  AVEN_COMMAND_NAVIGATION,
  AVEN_COMMAND_OPEN_TAB,
  AVEN_COMMAND_CLOSED_TAB,
  AVEN_COMMAND_HISTORY,
  AVEN_COMMAND_SUGGESTION,
  AVEN_COMMAND_ACTION,
  AVEN_COMMAND_BROWSE,
  AVEN_COMMAND_FREQUENT,
  AVEN_COMMAND_FOLIO,
};

// NAVIGATION.id marks an opted-in native DEFAULT search independently of its
// localized label. Legacy, direct-URL and custom-provider navigation keep "".
#define AVEN_COMMAND_NATIVE_SEARCH_ID "native-search"

enum AvenCoreCommandBarSubmission {
  AVEN_COMMAND_NONE = 0,
  AVEN_COMMAND_USE_PROVIDER,
  AVEN_COMMAND_NAVIGATE,
  AVEN_COMMAND_SELECT_TAB,
  // Value 4 is reserved by AVEN_PROFILE_COMMAND_NEW_DOCUMENT.
  AVEN_COMMAND_RUN_ACTION = 5,
  AVEN_COMMAND_BROWSE_ACTIONS,
  AVEN_COMMAND_NAVIGATE_NEW_TAB,
};

// Optional on Windows. Legacy and dedicated split sessions retain the old
// row kinds. Only advertise destinations owned by the presenting window.
// RUN_ACTION carries a catalog identifier. BROWSE_ACTIONS supplies a query
// for the existing editor. Neither value is a navigation request.
enum AvenWindowsCommandCapability {
  AVEN_COMMAND_DOWNLOADS = 1,
  AVEN_COMMAND_MEDIA = 2,
  AVEN_COMMAND_SPACES = 4,
  AVEN_COMMAND_ARCHIVE = 8,
  AVEN_COMMAND_SHORTCUTS = 16,
  AVEN_COMMAND_SETTINGS = 32,
  AVEN_COMMAND_CHROMIUM = 64,
  AVEN_COMMAND_DETACHED = 128,
  AVEN_COMMAND_PIN = 256,
  AVEN_COMMAND_DUPLICATE = 512,
  AVEN_COMMAND_SPLIT = 1024,
};
int32_t aven_core_command_windows_catalog(AvenCoreCommandBarHandle session,
                                          int32_t capabilities);
int32_t aven_core_command_is_local(AvenCoreCommandBarHandle session);
// Optional Windows Canvas build. The UI thread opts in on open and refreshes
// before each row visit. A Folio row's ID is document UUID.generation UUID.
// Only the native Folio action accepts it. It is never a page destination.
int32_t aven_core_command_enable_folios(AvenCoreCommandBarHandle session);
// Only catalog settings destinations can be restored. Opening also checks
// the exact Space, selected tab, site (if applicable) and profile access.
int32_t aven_core_command_settings_allowed(const char* address);
char* aven_core_command_open_settings(AvenCoreWorkspaceHandle workspace,
                                      void* child,
                                      const char* space,
                                      const char* selected,
                                      const char* profile,
                                      const char* address,
                                      int32_t* status,
                                      char** error);

enum AvenCoreSplitCommandSubmission {
  AVEN_SPLIT_COMMAND_NONE = 0,
  AVEN_SPLIT_COMMAND_USE_PROVIDER,
  AVEN_SPLIT_COMMAND_COMMITTED,
};

// A new command bar pins its initial Space/profile. Cancel and open a new
// session when the workspace changes browsing context. Call on its UI thread.
AvenCoreCommandBarHandle aven_core_command_open(
    AvenCoreWorkspaceHandle workspace,
    int32_t edit_current);
// Open an ordinary child command session. Use the existing command functions
// with this handle. Close the command even if the child closes first, after
// which it returns no results. Edit mode uses the selected tab's profile.
AvenCoreCommandBarHandle aven_core_regular_window_command_open(
    AvenCoreRegularWindowHandle child,
    int32_t edit_current);
// Uses local private tabs, search providers and direct navigation. The
// command's history ABI never issues a request for a private session.
AvenCoreCommandBarHandle aven_core_private_window_command_open(
    AvenCorePrivateWindowHandle window,
    int32_t edit_current);
// Returns null when the active Space has no available anchor or is full.
AvenCoreCommandBarHandle aven_core_command_open_split(
    AvenCoreWorkspaceHandle workspace);
// Optional owner-scoped Split command. Authenticate workspace/child; null child
// means this workspace's actual primary. Full capability pairs this symbol with
// aven_core_workspace_split_in_window. Existing command functions submit/cancel
// this session; cancel is read-only. New URLs resolve their assigned regular
// website profile before returning a saved pane. No native request is issued.
AvenCoreCommandBarHandle aven_core_command_open_split_in_window(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle child);

void aven_core_command_close(AvenCoreCommandBarHandle session);
void aven_core_command_set_query(AvenCoreCommandBarHandle session,
                                 const char* query);
void aven_core_command_clear_provider(AvenCoreCommandBarHandle session);
char* aven_core_command_provider_name(AvenCoreCommandBarHandle session);
// Explicitly request history for the visible command session. The token,
// profile UUID and trimmed UTF-8 query are owned strings. An empty query is
// valid. A null token means no request. Use the returned profile's engine
// history context and echo that actual context UUID with the completion.
char* aven_core_command_begin_history(AvenCoreCommandBarHandle session,
                                      char** profile_id,
                                      char** query);
// Complete once on the owning UI thread, with up to 20 ranked engine rows.
// count -1 means unavailable; 0 means no matches. Times are Unix seconds.
// URL/title arrays and times are borrowed during the call. Titles may be null.
// Returns 1 for an accepted completion. Revisit rows after a successful call.
int32_t aven_core_command_finish_history(AvenCoreCommandBarHandle session,
                                         const char* token,
                                         const char* profile_id,
                                         const char* const* urls,
                                         const char* const* titles,
                                         const double* visited,
                                         int32_t count);
// Optional counted result path: up to 512 recent and 64 verified Top Sites
// candidates. Counts are borrowed like visited and required for nonempty input.
int32_t aven_core_command_finish_counted_history(
    AvenCoreCommandBarHandle session,
    const char* token,
    const char* profile_id,
    const char* const* urls,
    const char* const* titles,
    const double* visited,
    const int32_t* counts,
    int32_t count);
int32_t aven_core_command_history_unavailable(AvenCoreCommandBarHandle session);
// Optional. The selected row's editable text after the latest visit, or
// null. Release with aven_core_dispose_string. Preview is 1 only after an
// explicit selection. With this capability, INT32_MIN resets the selection
// to the unchanged draft without issuing another lookup.
char* aven_core_command_completion(AvenCoreCommandBarHandle session,
                                   int32_t* preview);
void aven_core_command_move_selection(AvenCoreCommandBarHandle session,
                                      int32_t offset);
typedef void (*AvenCoreCommandBarVisitor)(void* context,
                                          int32_t kind,
                                          const char* id,
                                          const char* title,
                                          const char* detail,
                                          const char* action,
                                          int32_t selected,
                                          int32_t enabled);
// Row strings are borrowed for the callback only. Don't mutate a session from
// its visitor. Submit with index -1 to use the current keyboard selection.
void aven_core_command_visit(AvenCoreCommandBarHandle session,
                             void* context,
                             AvenCoreCommandBarVisitor visitor);
// Optional visit variant. Up to five AVEN_COMMAND_FREQUENT rows follow
// the selectable list. Their explicit indices support decoration and submit
// but remain outside arrow selection, provider Tab and default Return.
void aven_core_command_visit_frequent(AvenCoreCommandBarHandle session,
                                      void* context,
                                      AvenCoreCommandBarVisitor visitor);
// Optional presentation-only metadata for a row in the last valid visit.
// index -1 addresses the selected provider. Returns 0 for a stale session or
// missing row/provider. Bytes are bounded to 1 MiB and always empty in private.
// Copy all borrowed data inside the callback; publish only after a return of 1.
// Do not mutate or reenter the command/workspace from its visitor.
typedef void (*AvenCoreCommandDecorationVisitor)(void* context,
                                                 const char* profile_id,
                                                 const char* id,
                                                 const char* favicon_tab_id,
                                                 const char* favicon_url,
                                                 const char* custom_icon,
                                                 const uint8_t* bytes,
                                                 int32_t size);
int32_t aven_core_command_visit_decoration1(
    AvenCoreCommandBarHandle session,
    int64_t index,
    void* context,
    AvenCoreCommandDecorationVisitor visitor);
char* aven_core_command_submit(AvenCoreCommandBarHandle session,
                               int64_t index,
                               int32_t provider_only,
                               int32_t* kind);
// Optional pure scoped-Split submission preflight. It resolves the same current
// visible result as submit without changing provider/query, shown rows, session
// revisions, selection or disk. kind uses AvenCoreCommandBarSubmission; value
// is the provider name, selected tab UUID or resolved URL. Non-provider rows
// also return the exact URL and effective registered regular profile. Query,
// provider identity and the existing row/context revisions support an exact
// repeated comparison after native profile loading. Strings are borrowed only
// during the single visitor call. Do not mutate or close a handle in it.
// Returns0 and calls no visitor for stale/unshown/invalid/legacy sessions.
typedef void (*AvenCoreSplitSubmissionVisitor)(void* context,
                                               int32_t kind,
                                               const char* value,
                                               const char* url,
                                               const char* profile,
                                               uint64_t rows_revision,
                                               uint64_t context_revision,
                                               const char* query,
                                               const char* provider);
int32_t aven_core_command_prepare_split_submission(
    AvenCoreCommandBarHandle session,
    int64_t index,
    int32_t provider_only,
    void* context,
    AvenCoreSplitSubmissionVisitor visitor);

// Split sessions and ordinary bars with a current split anchor accept this.
// COMMITTED returns the selected pane UUID after the Workspace saves.
// Re-read projections to mount pages;
// this result does not request another navigation. USE_PROVIDER returns the
// selected provider's name. The returned string is owned. NONE changes
// neither split nor tab selection.
char* aven_core_command_submit_split(AvenCoreCommandBarHandle session,
                                     int64_t index,
                                     int32_t provider_only,
                                     int32_t* kind);

enum AvenCoreSpaceAppearance {
  AVEN_SPACE_AUTOMATIC = 0,
  AVEN_SPACE_LIGHT,
  AVEN_SPACE_DARK,
};

// Bounded shared password/passcode policy. Text uses its explicit UTF-8 byte
// count, without a terminator. Invalid input returns 0; native callers fail
// closed if either optional policy export is absent.
int32_t aven_core_space_secret_is_valid(const char* text, uint64_t byte_count);
uint32_t aven_core_space_retry_seconds(uint32_t failures);

// Preview 1 (solid), 2 or 3 colors without saving. Handle -1 resolves the
// supplied palette, 0 moves the primary, and 1 or 2 adjusts a trio's spread.
// Hues use turns. All inputs must be finite. On success (1), unused hues are
// zero. Invalid input or a locked handle returns 0 and leaves outputs intact.
int32_t aven_core_space_gradient_resolve(int32_t count,
                                         double hue,
                                         double spread,
                                         double saturation,
                                         int32_t handle,
                                         double requested_hue,
                                         double requested_saturation,
                                         double* primary,
                                         double* second,
                                         double* third,
                                         double* resolved_spread,
                                         double* resolved_saturation);

// Opacity/grain overrides use -1 to inherit the workspace default. Effective
// values are always 0...1. Gradient count is 0, 2, or 3.
typedef void (*AvenCoreSpaceStyleVisitor)(void* context,
                                          const char* name,
                                          const char* symbol,
                                          const char* tint,
                                          int32_t appearance,
                                          double opacity,
                                          double grain,
                                          double effective_opacity,
                                          double effective_grain,
                                          int32_t gradient_count,
                                          double hue,
                                          double spread,
                                          double saturation,
                                          double second_hue,
                                          double third_hue);
void aven_core_workspace_visit_space_style(AvenCoreWorkspaceHandle workspace,
                                           const char* id,
                                           void* context,
                                           AvenCoreSpaceStyleVisitor visitor);

// Resolve a draft name using the same blank-name fallback as the Space
// editor. The caller owns the result and disposes it with
// aven_core_dispose_string. Invalid UTF-8 or a missing input returns NULL.
char* aven_core_space_editor_name(const char* draft, const char* saved);

// Edit identity and theme together. An empty tint means default. A gradient
// and a solid tint cannot be set at the same time.
int32_t aven_core_workspace_edit_space(AvenCoreWorkspaceHandle workspace,
                                       const char* id,
                                       const char* name,
                                       const char* symbol,
                                       const char* tint,
                                       int32_t appearance,
                                       double opacity,
                                       double grain,
                                       int32_t gradient_count,
                                       double hue,
                                       double spread,
                                       double saturation,
                                       char** error);

// Prepare (3), commit (1), or cancel (2) one exact regular owner's Space
// profile change. A retiring Live Folder row has its original ID and address
// and an empty next ID. Check its live document but never reopen its address.
// Legacy prepare (0) refuses changes requiring this additional unload check.
// Existing-target prepare is read-only. A null target first
// atomically creates the Profile, then prepares assignment at fresh revisions.
// This replaces that owner's previous ticket. Commit consumes the same ticket
// only after exact revisions and owner/Space/source-profile validation, then
// atomically saves all live and saved-window selections. A stale ticket cannot
// consume a newer request.
// A null target uses name/optional single-character icon. A later canceled or
// failed assignment retains that created Profile. Cancel only retires the plan;
// it never writes or removes a Profile. Existing targets require empty
// name/icon. The visitor first receives empty old/new/address strings and the
// target Profile ID, then the complete inherited-tab old/new/address mapping.
// Strings are borrowed; visitors cannot mutate or release the Workspace.
// Explicitly profile-bound tabs keep their identity. The caller must approve
// all affected live-page unloads before commit, retaining every page until a
// successful save. Preparing the current profile gives a read-only menu lease.
// Resolving its later choice passes that nonzero ticket to prepare again,
// requiring the original revisions before replacing the lease with the chosen
// change.
typedef void (*AvenCoreSpaceProfileChangeVisitor)(void* context,
                                                 const char* previous_tab,
                                                 const char* next_tab,
                                                 const char* address,
                                                 const char* profile);
int32_t aven_core_workspace_change_space_profile(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle source,
    int32_t operation,
    const char* space,
    const char* source_profile,
    const char* target_profile,
    const char* name,
    const char* icon,
    uint64_t* ticket,
    void* context,
    AvenCoreSpaceProfileChangeVisitor visitor,
    char** error);
// Same guarded plan/persistence/unload contract, explicitly targeting an
// inactive manager column without selecting it. The native manager binding
// must validate the exact owner/current publication before preparing it.
int32_t aven_core_workspace_change_space_profile_in_manager(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle source,
    int32_t operation,
    const char* space,
    const char* source_profile,
    const char* target_profile,
    const char* name,
    const char* icon,
    uint64_t* ticket,
    void* context,
    AvenCoreSpaceProfileChangeVisitor visitor,
    char** error);

// Optional engine-backed profile Search support. These five additive exports
// preserve the existing command submission and Workspace ABI. Use all handles
// only on their owning UI thread; do not release them inside a visitor.
//
// Mirror only Chromium-effective readback. Known keywords update the existing
// Core fallback; custom keywords keep it. A failed atomic save leaves Workspace
// unchanged. Chromium is independent and is NOT rolled back by this function.
// Retry with a freshly read engine snapshot. Returns WorkspaceStatus; dispose
// any owned error with aven_core_dispose_string.
int32_t aven_core_workspace_mirror_search_preferences(
    AvenCoreWorkspaceHandle workspace,
    const char* profile_id,
    const char* effective_keyword,
    int32_t effective_suggestions,
    char** error);

enum AvenCoreNativeSearchState {
  AVEN_NATIVE_SEARCH_LOADING = 0,
  AVEN_NATIVE_SEARCH_READY,
  AVEN_NATIVE_SEARCH_UNAVAILABLE,
};
// Explicitly opt this session into actual native default-search destinations.
// Cross-check current profile/query and the exact set of field search text plus
// current Core suggestions (at most6 unique texts). READY supplies every text
// once with its native-generated credential-free HTTP(S) URL. Zero targets is
// valid for a direct URL/provider field. LOADING/UNAVAILABLE require count0 and
// null arrays. All strings/arrays are borrowed and copied before return.
// The host gathers suggestion texts through command_visit, generates all URLs
// with one exact profile/engine generation, calls this setter, then publishes
// rows. Never accept URLs from arbitrary UI callbacks. Core owns URL/profile
// admission for rows and BOTH existing regular/split submission transactions.
// effective_suggestions is the current Chromium-effective0/1 preference,
// independent of a failed Workspace mirror. Off retires pending/displayed
// suggestions. The host rechecks effective preference before start/delivery.
// native_epoch increases on semantic engine/template/suggestion-endpoint or
// effective-preference change even if generated URLs match. A new epoch retires
// pending/finished suggestions; its first batch excludes those old texts. Lower
// epochs refuse. Query edits retain allowance only in the same Core context;
// context changes require a fresh projection. An unchanged epoch is stable.
// Query/provider/context changes clear projections while native opt-in remains,
// so native sessions never silently use the enum fallback. An identical setter
// preserves selection and displayed revision. Changed projections require a
// fresh visit before submitting. Returns1 on acceptance,0 without mutation on
// invalid/stale/duplicate/conflicting/unknown inputs. Old sessions are
// unchanged.
int32_t aven_core_command_set_native_search(AvenCoreCommandBarHandle session,
                                            const char* profile_id,
                                            const char* field_query,
                                            const char* const* search_texts,
                                            const char* const* resolved_urls,
                                            int32_t count,
                                            int32_t state,
                                            int32_t effective_suggestions,
                                            uint64_t native_epoch);
// Explicit opt-in. Returns owned request token/profile/query strings, or null
// when Core declines (including no native opt-in or any private session).
// Required outputs must
// be distinct. Use only this profile's current native engine HTTPS endpoint.
// Host cancels on engine change/owner retirement; no redirects, cookies or
// credentials. These functions perform no networking. Dispose all strings.
char* aven_core_command_begin_suggestions(AvenCoreCommandBarHandle session,
                                          char** profile_id,
                                          char** query);
// Echo token/profile once. endpoint and response are borrowed; response is at
// most 1 MiB. success must be 0/1. Failure uses null endpoint/response and
// size0. Success requires a credential-free HTTPS endpoint derived by the
// native engine, never an arbitrary UI URL. Core parses with SearchSuggestions
// and checks query/provider/context identity. Returns1 only for accepted
// current completion. Revisit rows after acceptance. Opted-in sessions may
// expose the additive row kind AVEN_COMMAND_SUGGESTION (5); old sessions never
// do.
int32_t aven_core_command_finish_suggestions(AvenCoreCommandBarHandle session,
                                             const char* token,
                                             const char* profile_id,
                                             const char* endpoint,
                                             const uint8_t* response,
                                             size_t response_size,
                                             int32_t success);
// The sole internal-page action, fixed to chrome://settings/searchEngines.
// Null child targets primary; otherwise child must belong to workspace and
// remain registered. expected_space and nullable expected_selected_tab must
// match that owner's selection. Selects/creates a Space for profile_id and
// adds its management tab in one scoped save, preserving other windows.
// General navigation remains HTTP(S)-only. Host must first load/validate the
// target engine profile and later admit only this exact internal page during
// mounting/restoration. Returns owned tab UUID only after save; dispose result
// and error. Status is AvenCoreWorkspaceStatus. No private handle is accepted.
char* aven_core_workspace_open_profile_search_settings(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle child,
    const char* expected_space,
    const char* expected_selected_tab,
    const char* profile_id,
    int32_t* status,
    char** error);

// Optional sidebar favicon data, using existing AvenTab.faviconData storage.
// Tab keys are open tab UUIDs or "archive:<archive record UUID>" for
// an accessible saved record. Archive keys never resolve live tabs.
// Borrowed bytes may be TIFF or another native image encoding; copy in visitor.
// Registered regular child or null primary only; private handles never qualify.
// No mutation or handle retirement during visitor. At most 1 MiB per image.
// OK invokes visitor once (null/zero means no saved image); refusal invokes
// none.
typedef void (*AvenCoreFaviconVisitor)(void* context,
                                       const char* custom_icon,
                                       const uint8_t* bytes,
                                       int32_t count);
int32_t aven_core_workspace_visit_tab_favicon_in_window(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle window,
    const char* tab,
    void* context,
    AvenCoreFaviconVisitor visitor);
// One existing atomic navigation/metadata save, including its qualified
// favicon. Recheck the actual live page/document on the client before calling;
// Core checks exact previous saved URL, actual profile/policy, registered owner
// and close/pending-navigation conflicts. Nonempty copied image bytes must fit
// 1 MiB. Failure preserves prior model/file; an unchanged request may retry
// explicitly.
int32_t aven_core_workspace_update_navigation_favicon(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle window,
    const char* tab,
    const char* expected_url,
    const char* committed_url,
    const char* title,
    const char* actual_profile,
    const uint8_t* bytes,
    int32_t count,
    char** error);

// Transient private Quick View, existing private generation/profile only.
// Actions: begin(0), request close(1), cancel close(2), finish close(3),
// discard before close(4), adopt live preview as private tab(5).
// Returns a copied id/token only after success; never persists regular data.
char* aven_core_private_window_hover_action(AvenCorePrivateWindowHandle session,
                                            const char* generation,
                                            int32_t action,
                                            const char* source_or_preview,
                                            const char* page_instance,
                                            const char* token,
                                            const char* address,
                                            const char* title);

// Existing shared hover preference: Shift, Alt, Control, Windows, Off (0..4).
// -1/refusal leaves the caller's presentation inert. Strings use core dispose.
int32_t aven_core_workspace_hover_modifier(AvenCoreWorkspaceHandle workspace);
int32_t aven_core_workspace_set_hover_modifier(
    AvenCoreWorkspaceHandle workspace,
    int32_t modifier,
    char** error);
char* aven_core_workspace_hover_profile(AvenCoreWorkspaceHandle workspace,
                                        AvenCoreRegularWindowHandle child,
                                        const char* source,
                                        const char* source_profile,
                                        const char* address,
                                        const char* preview_profile,
                                        int32_t can_reopen);
char* aven_core_workspace_begin_hover_quick_view(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle child,
    const char* source,
    const char* source_profile,
    const char* preview_profile,
    const char* address,
    const char* page_instance);

// Sizing uses the same window-scoped revision check as split commands.
int32_t aven_core_workspace_split_sizing_in_window(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle child,
    const char* space,
    const char* split,
    double* primary,
    double* secondary,
    double* tertiary,
    int32_t* axis);
int32_t aven_core_workspace_resize_split_in_window(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle child,
    int32_t phase,
    const char* space,
    const char* selected,
    const char* split,
    double primary,
    double secondary,
    double tertiary,
    int32_t axis,
    uint64_t* workspace_revision,
    uint64_t* rows_revision);

// Private sizing uses its existing ephemeral session and private revision.
int32_t aven_core_private_window_split_sizing(
    AvenCorePrivateWindowHandle window,
    const char* generation,
    const char* split,
    double* primary,
    double* secondary,
    double* tertiary,
    int32_t* axis);
int32_t aven_core_private_window_resize_split(
    AvenCorePrivateWindowHandle window,
    const char* generation,
    int32_t phase,
    const char* selected,
    const char* split,
    double primary,
    double secondary,
    double tertiary,
    int32_t axis,
    uint64_t* revision);

#ifdef __cplusplus
}
#endif

#endif  // AVEN_DESKTOP_PROTOTYPE_AVEN_CORE_BRIDGE_H_
