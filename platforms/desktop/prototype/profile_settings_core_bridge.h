#ifndef AVEN_DESKTOP_PROFILE_SETTINGS_CORE_BRIDGE_H_
#define AVEN_DESKTOP_PROFILE_SETTINGS_CORE_BRIDGE_H_

#include <stdint.h>
#include "history_import_core_bridge.h"
#include "gecko_bookmark_core_bridge.h"
#include "favicon_import_core_bridge.h"
#ifdef __cplusplus
extern "C" {
#endif

// Owning UI sequence only. Visitors synchronously copy borrowed UTF-8 strings.
// Explicit stale profile IDs refuse; callers supply their current source
// profile for initial selection. No browser credential/site data is accessed.
typedef void (*AvenCoreSettingsProfileVisitor)(void*,
                                               const char* id,
                                               const char* name,
                                               const char* icon,
                                               int64_t spaces,
                                               int32_t accessible);
typedef void (*AvenCoreProfileSettingsVisitor)(void*,
                                               const char* id,
                                               int32_t archive_hours,
                                               const char* new_document,
                                               int64_t archived_count,
                                               int32_t can_remove);
// Read-only. Catalog membership never confers playback capability or consent.
typedef void (*AvenCoreStreamingSiteVisitor)(void*, const char* host);
int32_t aven_core_streaming_sites_visit(void*, AvenCoreStreamingSiteVisitor);
enum {
  AVEN_STREAMING_HIDDEN = 0,
  AVEN_STREAMING_STANDARD = 1,
  AVEN_STREAMING_LISTED = 2,
};
int32_t aven_core_streaming_page_status(void* workspace,
                                        const char* space,
                                        const char* tab,
                                        const char* profile,
                                        const char* committed_url,
                                        int32_t is_private);
// Check the destination as a new tab in the requesting extension's profile.
int32_t aven_core_extension_destination_allowed(void* workspace,
                                                const char* profile,
                                                const char* address);
// Pass only enabled actions from this profile. A null toggle reads pins.
typedef void (*AvenCoreExtensionPinVisitor)(void*, const char* id);
int32_t aven_core_space_extension_pins(void* workspace,
                                       const char* profile,
                                       const char* space,
                                       const char* available_ids_csv,
                                       const char* toggle_id,
                                       void*,
                                       AvenCoreExtensionPinVisitor);
// Private pins are caller-owned and never touch the workspace.
int32_t aven_core_session_extension_pins(const char* current_ids_csv,
                                         const char* available_ids_csv,
                                         const char* toggle_id,
                                         void*,
                                         AvenCoreExtensionPinVisitor);
int32_t aven_core_profile_settings_visit(void* workspace,
                                         const char* profile,
                                         void*,
                                         AvenCoreSettingsProfileVisitor,
                                         AvenCoreProfileSettingsVisitor);
int32_t aven_core_profile_settings_set_archive_hours(void*,
                                                     const char* profile,
                                                     int32_t expected,
                                                     int32_t value,
                                                     char** error);
int32_t aven_core_profile_settings_set_document(void*,
                                                const char* profile,
                                                const char* expected,
                                                const char* value,
                                                char** error);

enum AvenCoreProfileSettingsEdit {
  AVEN_PROFILE_CREATE,
  AVEN_PROFILE_EDIT,
  AVEN_PROFILE_REMOVE,
  AVEN_PROFILE_CLEAR_ARCHIVE,
};
// A draft captures the exact original profile and (for clearing) archive IDs.
// Cancel only releases it. Save revalidates profile/access/refs and atomically
// persists before publication; failures leave the entire durable state intact.
void* aven_core_profile_settings_draft_open(void*,
                                            const char* profile,
                                            int32_t kind);
typedef void (*AvenCoreProfileEditVisitor)(void*,
                                           const char* name,
                                           const char* icon,
                                           int32_t valid);
int32_t aven_core_profile_settings_draft_visit(void*,
                                               void*,
                                               AvenCoreProfileEditVisitor);
int32_t aven_core_profile_settings_draft_edit(void*,
                                              const char* name,
                                              const char* icon);
char* aven_core_profile_settings_draft_save(void*,
                                            int32_t* status,
                                            char** error);
void aven_core_profile_settings_draft_close(void*);

// Returns a page, -1 for refusal, or the pending flag for a startup probe.
// The visitor copies each built-in engine and the initial preferences.
typedef void (*AvenOnboardingVisitor)(void*,
                                      const char* profile,
                                      int32_t ads,
                                      int32_t trackers,
                                      const char* name,
                                      const char* keyword);
int32_t aven_core_workspace_onboarding(void* workspace,
                                       int32_t action,
                                       int32_t expected_page,
                                       int32_t ads,
                                       int32_t trackers,
                                       const char* keyword,
                                       void*,
                                       AvenOnboardingVisitor);

// Only parsing and releasing a detached parse result may run off the UI
// sequence. Review and commit require the same workspace, Space and profile.
enum AvenBookmarkSource {
  AVEN_BOOKMARK_HTML,
  AVEN_BOOKMARK_MARKDOWN,
  AVEN_BOOKMARK_CHROMIUM,
};
typedef void (*AvenBookmarkDestination)(void*,
                                        const char* space,
                                        const char* profile,
                                        const char* space_name,
                                        const char* profile_name);
typedef void (*AvenBookmarkSummary)(void*,
                                    int32_t pins,
                                    int32_t folders,
                                    int32_t duplicates,
                                    int32_t skipped);
int32_t aven_core_bookmark_targets(void*, void*, AvenBookmarkDestination);
void* aven_core_bookmark_parse(int32_t format, const uint8_t*, int32_t size);
// One Chrome profile. Null and zero means absent. Use -1 for a failed
// read. Readable bits include valid empty trees. Close the returned plan
// with aven_core_bookmark_close, including after adding it to a profile.
enum AvenChromeBookmarkStore {
  AVEN_CHROME_LOCAL = 1,
  AVEN_CHROME_ACCOUNT = 2,
};
void* aven_core_chrome_bookmarks(const uint8_t* local,
                                 int32_t local_size,
                                 const uint8_t* account,
                                 int32_t account_size,
                                 int32_t* readable);
void aven_core_bookmark_close(void*);
int32_t aven_core_bookmark_apply(void* workspace,
                                 void* draft,
                                 const char* space,
                                 const char* profile,
                                 int32_t commit,
                                 void*,
                                 AvenBookmarkSummary);

// Detached profile plans own all accepted source bytes. Add/close may run
// off-thread. Review seals the plan to one regular workspace before commit.
enum AvenBrowserFormat {
  AVEN_BROWSER_CHROMIUM,
  AVEN_BROWSER_OPERA,
  AVEN_BROWSER_ZEN,
  AVEN_BROWSER_ARC,
  AVEN_BROWSER_DIA,
  AVEN_BROWSER_DATABASE,
  AVEN_BROWSER_DATABASE_WITH_VISITS,
  AVEN_BROWSER_FIREFOX = 7,
  AVEN_BROWSER_CHROMIUM_TABS = 8,
};
typedef void (*AvenBrowserSpace)(void*,
                                 const char* space,
                                 const char* profile,
                                 int32_t essentials,
                                 int32_t pins,
                                 int32_t tabs,
                                 int32_t folders,
                                 int32_t total_profiles,
                                 int32_t duplicates,
                                 int32_t skipped);
// Opt-in listing links only. The worker supplies bounded Chromium metadata
// immediately after an accepted source. UI choices replace the selection
// on a live reviewed draft. Neither operation installs or enables software.
typedef void (*AvenExtensionListing)(void*,
                                     int32_t index,
                                     const char* id,
                                     const char* name,
                                     int32_t enabled,  // -1 when unknown
                                     int32_t eligible);
int32_t aven_core_browser_import_extension_listings(void* draft,
                                                    const uint8_t* preferences,
                                                    int32_t size,
                                                    const uint8_t* overrides,
                                                    int32_t override_size,
                                                    void*,
                                                    AvenExtensionListing);
int32_t aven_core_browser_import_extension_choices(void* draft,
                                                   const int32_t* indices,
                                                   int32_t count,
                                                   void*,
                                                   AvenBrowserSpace);
int32_t aven_core_browser_import_setup(void* workspace);
int32_t aven_core_browser_import_candidate(const char* name, int32_t standard);
// Optional saved-tab capability. Zero excludes this filename.
int64_t aven_core_browser_import_snapshot_time(const char* name);
enum AvenBrowserAddResult {
  AVEN_BROWSER_LIMIT = -1,
  AVEN_BROWSER_INVALID = 0,
  AVEN_BROWSER_ADDED = 1,
  AVEN_BROWSER_UNREADABLE_SESSION = 2,
  // A readable tree with no pins returns this value plus its skipped count.
  // It does not allocate a draft or change earlier additions.
  AVEN_BROWSER_NO_PINS = 3,
};
int32_t aven_core_browser_import_add(void** draft,
                                     int32_t format,
                                     const char* name,
                                     const uint8_t*,
                                     int32_t size,
                                     const uint8_t* prefs,
                                     int32_t prefs_size,
                                     const uint8_t* containers,
                                     int32_t containers_size,
                                     void* detached_bookmarks);
// Optionally request an existing regular profile for one container-free
// Firefox source. Only the reviewing workspace may authorize this binding.
int32_t aven_core_browser_import_firefox_target(void* draft,
                                                const char* space,
                                                const char* profile);
// Preview/commit (0/1) or setup-only Dia / Firefox preview/commit (2/3).
enum AvenDiaImportAction { AVEN_DIA_PREVIEW = 2, AVEN_DIA_COMMIT = 3 };
typedef void (*AvenDiaPin)(void*,
                           int32_t position,
                           const char* address,
                           const char* space,
                           int32_t checked);
// Call on a reviewed Dia draft. Position 0 reads without editing. Returns
// the number of choices, or -1 for an invalid or retired review.
int32_t aven_core_browser_import_dia_pins(void* draft,
                                          int32_t offset,
                                          int32_t position,
                                          int32_t checked,
                                          int32_t* selected,
                                          void* sink,
                                          AvenDiaPin row,
                                          AvenBrowserSpace summary);
// Attach explicitly scanned Dia directory names before first preview.
// Option labels (space=0) precede one selected index per Space. Position
// zero reads, -1 resets and positive values edit a one-based Space row.
// Option zero means a separate destination. All pointers are borrowed.
int32_t aven_core_browser_import_dia_sources(void* draft,
                                             const char* const* directories,
                                             int32_t count,
                                             const uint8_t* local_state,
                                             int32_t size);
typedef void (*AvenDiaProfile)(void*,
                               int32_t space,
                               int32_t option,
                               const char* label);
int32_t aven_core_browser_import_dia_profiles(void* draft,
                                              int32_t position,
                                              int32_t option,
                                              void* sink,
                                              AvenDiaProfile row,
                                              AvenBrowserSpace summary);
// -1 selects or clears all Spaces, 0 reads, positive rows are one-based.
typedef void (*AvenBrowserSpaceChoice)(void*,
                                       int32_t position,
                                       int32_t included);
int32_t aven_core_browser_import_spaces(void* draft,
                                        int32_t position,
                                        int32_t checked,
                                        void* sink,
                                        AvenBrowserSpaceChoice row,
                                        AvenBrowserSpace summary);
// A separately chosen portable file produces a browser draft. Release it
// with aven_core_browser_import_close. No live browser stores are consulted.
void* aven_core_browser_import_archive(int32_t format,
                                       const uint8_t* bytes,
                                       int32_t count);
int32_t aven_core_browser_import_layout(void* draft,
                                        int32_t* preserved,
                                        int32_t* separate,
                                        int32_t* archived,
                                        int32_t* excess);
int32_t aven_core_browser_import_apply(void* workspace,
                                       void* draft,
                                       int32_t commit,
                                       void*,
                                       AvenBrowserSpace);
typedef void (*AvenBrowserSource)(void*,
                                  const char* history_profile,
                                  const char* icon_url);
int32_t aven_core_browser_import_source(void* draft,
                                        void* sink,
                                        AvenBrowserSource visit);
// Optional. Query only after AVEN_BROWSER_ADDED on the worker. Returns zero
// for a source without a readable bookmark tree or a sealed draft.
int32_t aven_core_browser_import_bookmark_summary(void* draft,
                                                  void* sink,
                                                  AvenBookmarkSummary visit);
int32_t aven_core_browser_import_icon(void* draft,
                                      const char* url,
                                      const uint8_t* png,
                                      int32_t count);
int32_t aven_core_browser_import_history(void* workspace,
                                         void* draft,
                                         const char* profile);
void aven_core_browser_import_close(void* draft);

// Capture on the workspace thread. The byte span is valid only during the
// synchronous sink callback, which can run on a detached file worker.
typedef int32_t (*AvenWorkspaceExportBytes)(void*, const uint8_t*, int32_t);
void* aven_core_workspace_export_capture(void* workspace);
int32_t aven_core_workspace_export_write(void* snapshot,
                                         void* context,
                                         AvenWorkspaceExportBytes sink);
void aven_core_workspace_export_close(void* snapshot);

// Restore operations use a fresh detached export capture. A preview owns
// the reviewed bytes, and must be released even when the user cancels.
enum AvenRestoreAction {
  AVEN_RESTORE_QUERY = 0,
  AVEN_RESTORE_SCHEDULE = 1,
  AVEN_RESTORE_CANCEL = 2,
};
enum AvenRestoreStatus {
  AVEN_RESTORE_UNAVAILABLE = 0,
  AVEN_RESTORE_IDLE = 1,
  AVEN_RESTORE_SCHEDULED = 2,
  AVEN_RESTORE_FAILED = 3,
  AVEN_RESTORE_PROTECTED = 4,
  AVEN_RESTORE_STALE = 5,
};
typedef void (*AvenRestoreVisitor)(void*,
                                   int32_t spaces,
                                   int32_t profiles,
                                   int32_t tabs,
                                   int32_t archived,
                                   int32_t matching,
                                   const char* sample_spaces);
void* aven_core_workspace_restore_preview(void* snapshot,
                                          const uint8_t* bytes,
                                          int32_t count,
                                          void* context,
                                          AvenRestoreVisitor visit);
// Each Settings window carries its own generation from query through
// schedule/cancel. On a stale result query again before another action.
int32_t aven_core_workspace_restore(void* snapshot,
                                    int32_t action,
                                    void* plan,
                                    uint64_t* generation);
void aven_core_workspace_restore_close(void* plan);

int32_t aven_core_workspace_recovery_directory(
    void* workspace,
    void* context,
    void (*receive)(void*, const char* path));

enum AvenCoreProfileSettingsPage {
  AVEN_PROFILE_PAGE_SEARCH,
  AVEN_PROFILE_PAGE_PRIVACY,
  AVEN_PROFILE_PAGE_COOKIES,
  AVEN_PROFILE_PAGE_PASSWORDS,
  AVEN_PROFILE_PAGE_PAYMENTS,
  AVEN_PROFILE_PAGE_NOTIFICATIONS,
  AVEN_PROFILE_PAGE_CLEAR_DATA,
  AVEN_PROFILE_PAGE_ADDRESSES,
  AVEN_PROFILE_PAGE_NEW_DOCUMENT,
  AVEN_PROFILE_PAGE_SETTINGS,
  AVEN_PROFILE_PAGE_EXTENSIONS,
};
// Additive command-bar opt-in for the matching Windows host. It appends one
// navigation-kind New Document row, preserving all existing row indexes. Only
// opted-in non-split sessions may return submission kind4 (owned value
// "newDocument" for regular, the admitted HTTPS URL for private). Old command
// ABI values0..3 and old sessions are unchanged.
enum { AVEN_PROFILE_COMMAND_NEW_DOCUMENT = 4 };
int32_t aven_core_command_enable_new_document(void* session);
// Read-only private intent: exact ephemeral generation/current selection and
// inherited initiating-profile preference. Never writes the regular Workspace.
struct AvenCorePrivateWindow;
char* aven_core_private_window_new_document(struct AvenCorePrivateWindow*,
                                            const char* generation,
                                            const char* expected_selected);
// Fixed destinations only. NEW_DOCUMENT uses BrowserCommand.newDocument's
// existing intent/preference in the requested profile's Space.
char* aven_core_profile_settings_page_url(void*,
                                          const char* profile,
                                          int32_t page);
// Existing locked-Space entry only; no authentication/provider operation.
char* aven_core_profile_settings_locked_space(void*, const char* profile);
char* aven_core_profile_settings_open_page(void*,
                                           void* child,
                                           const char* expected_space,
                                           const char* expected_tab,
                                           const char* profile,
                                           int32_t page,
                                           int32_t* status,
                                           char** error);

typedef void (*AvenCoreArchiveCandidateVisitor)(void*,
                                                const char* tab,
                                                const char* space,
                                                const char* profile,
                                                const char* url,
                                                double visited_at);
// Shared age/selection/pin/split/locked/pending-close policy, followed by host
// media/unload/visibility checks. Commit rechecks the exact candidate and all
// live regular-window selections. The host retires a loaded page only on OK.
int32_t aven_core_profile_settings_visit_archive_candidates(
    void*,
    double now,
    void*,
    AvenCoreArchiveCandidateVisitor);
int32_t aven_core_profile_settings_archive_candidate(void*,
                                                     const char* tab,
                                                     const char* space,
                                                     const char* profile,
                                                     const char* url,
                                                     double visited_at,
                                                     double now,
                                                     char** error);

#ifdef __cplusplus
}
#endif
#endif
