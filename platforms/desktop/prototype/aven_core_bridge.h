#ifndef AVEN_DESKTOP_PROTOTYPE_AVEN_CORE_BRIDGE_H_
#define AVEN_DESKTOP_PROTOTYPE_AVEN_CORE_BRIDGE_H_

#include <stdint.h>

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
};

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
};

// Use an absolute path in the app's own profile directory. A handle holds
// exclusive write access until closed. Call on the owning UI thread.
AvenCoreWorkspaceHandle aven_core_workspace_open(const char* path,
                                                 int32_t* status,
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

typedef struct AvenCoreRegularWindow* AvenCoreRegularWindowHandle;

// Open a regular child using the active Space of source_child, or of the
// primary when source_child is null. A supplied child must share this
// Workspace. The new child starts with no tab selected and opening does not
// save. Call on the owning UI thread outside Workspace visitor callbacks.
// Close each child after native teardown. Closing Workspace first leaves its
// children inert until they are individually closed and releases the file lock.
AvenCoreRegularWindowHandle aven_core_regular_window_open(
    AvenCoreWorkspaceHandle workspace,
    AvenCoreRegularWindowHandle source_child);
void aven_core_regular_window_close(AvenCoreRegularWindowHandle child);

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

enum AvenCoreBrowserPreference {
  AVEN_BROWSER_PREF_SHOW_FULL_URL = 0,
  AVEN_BROWSER_PREF_QUICK_VIEW_SHIFT_CLICK,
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

// Check the private generation and an HTTP(S) navigation for an existing
// private tab, or a new tab when tab_id is null. Returns the existing
// AvenCoreNavigationProfileDecision. The generation is a callback lifetime
// check. The native caller must independently verify the actual OTR context.
int32_t aven_core_private_window_check_navigation(
    AvenCorePrivateWindowHandle window,
    const char* generation,
    const char* url,
    const char* tab_id);

// Only ADD_TAB, SELECT_TAB, UPDATE_TAB and SET_SIDEBAR_VISIBLE/POSITION.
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
};

enum AvenCoreCommandBarSubmission {
  AVEN_COMMAND_NONE = 0,
  AVEN_COMMAND_USE_PROVIDER,
  AVEN_COMMAND_NAVIGATE,
  AVEN_COMMAND_SELECT_TAB,
};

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
int32_t aven_core_command_history_unavailable(AvenCoreCommandBarHandle session);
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
char* aven_core_command_submit(AvenCoreCommandBarHandle session,
                               int64_t index,
                               int32_t provider_only,
                               int32_t* kind);
// Only split sessions accept this operation. COMMITTED returns the selected
// pane UUID after the Workspace saves. Re-read projections to mount pages;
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

#ifdef __cplusplus
}
#endif

#endif  // AVEN_DESKTOP_PROTOTYPE_AVEN_CORE_BRIDGE_H_
