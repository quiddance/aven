#ifndef AVEN_DOWNLOAD_REPOSITORY_BRIDGE_H_
#define AVEN_DOWNLOAD_REPOSITORY_BRIDGE_H_

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef void* AvenDownloadRepositoryHandle;

enum AvenDownloadRepositoryStatus {
  AVEN_DOWNLOAD_REPOSITORY_OK = 0,
  AVEN_DOWNLOAD_REPOSITORY_INVALID,
  AVEN_DOWNLOAD_REPOSITORY_STORAGE,
  AVEN_DOWNLOAD_REPOSITORY_BUSY,
};

enum AvenDownloadRepositoryFlags {
  AVEN_DOWNLOAD_REPOSITORY_PAUSED = 1u << 0,
  AVEN_DOWNLOAD_REPOSITORY_CAN_RESUME = 1u << 1,
  AVEN_DOWNLOAD_REPOSITORY_BLOCKED = 1u << 2,
};

enum AvenDownloadRepositoryFileObservation {
  AVEN_DOWNLOAD_REPOSITORY_FILE_PRESENT = 0,
  AVEN_DOWNLOAD_REPOSITORY_FILE_MISSING,
  AVEN_DOWNLOAD_REPOSITORY_FILE_UNVERIFIED,
};

// States follow AvenCore DownloadState, in order: running, complete,
// cancelled, interrupted. kind is a DownloadKind value other than "all".
// The optional file_identity must come from a verified completed regular file.
// Path, source and file identity are trusted engine metadata, not UI input.
typedef struct AvenDownloadRepositorySnapshot {
  const char* guid;
  const char* name;
  const char* path;
  const char* source;
  const char* mime;
  const char* kind;
  const char* file_identity;
  double started;
  int64_t received;
  int64_t total;
  int64_t speed;
  int32_t state;
  uint32_t flags;
} AvenDownloadRepositorySnapshot;

typedef void (*AvenDownloadRepositoryVisitor)(void* context,
                                              const char* profile_uuid,
                                              const char* guid,
                                              const char* name,
                                              const char* source_host,
                                              const char* kind,
                                              double started,
                                              int64_t received,
                                              int64_t total,
                                              int64_t speed,
                                              int32_t state,
                                              uint32_t flags);

// Run every call, including construction and release, on the host's one
// serialized blocking database sequence. Never use the Chromium UI thread.
// The addon retains no caller-owned pointer or callback. The host enforces
// regular-profile authorization on each call and excludes private contexts.
// Keep input strings valid and NUL-terminated for the duration of each call.
// Path and source limits are 8192 UTF-8 bytes. The query limit is 512 bytes.
// Supply an absolute, application-owned local database path. ABI version is 1.
uint32_t aven_download_repository_version(void);
AvenDownloadRepositoryHandle aven_download_repository_open(const char* db_path,
                                                           int32_t* status);
void aven_download_repository_close(AvenDownloadRepositoryHandle handle);

// A batch contains at most 256 rows in one authorized regular profile.
int32_t aven_download_repository_upsert(
    AvenDownloadRepositoryHandle handle,
    const char* profile_uuid,
    const AvenDownloadRepositorySnapshot* rows,
    uint32_t count);

// Removes index metadata only. Chromium owns engine item removal and files.
int32_t aven_download_repository_remove(AvenDownloadRepositoryHandle handle,
                                        const char* profile_uuid,
                                        const char* guid);

// Visit up to 80 rows newest first for the explicit profile UUID. Set state
// to -1 for any state, kind to "all" or null for any kind, media_only to 0 or
// 1, and set before_guid null on the first page to ignore before_started.
// Cursor GUID and timestamp
// are copied from the previous page. Strings are borrowed for the callback,
// which must not call back into this addon. Path and identity never appear in
// results. Transfer flags describe stored observations. A current Chromium
// manager/item check is required before showing or executing an action.
int32_t aven_download_repository_visit(AvenDownloadRepositoryHandle handle,
                                       const char* profile_uuid,
                                       const char* query,
                                       const char* kind,
                                       int32_t state,
                                       int32_t media_only,
                                       double before_started,
                                       const char* before_guid,
                                       int32_t limit,
                                       void* context,
                                       AvenDownloadRepositoryVisitor visitor);

// Optional ABI 1 symbol. A current native regular-profile authorization and
// an absolute, canonical path matching the stored path byte-for-byte are
// required. Only PRESENT takes a nonempty identity from a verified file
// handle. MISSING means definitively absent. Use UNVERIFIED for a temporary
// failure to inspect the file. An identity mismatch or MISSING marks the
// exact record unavailable. UNVERIFIED leaves it alone. No file is modified.
// On OK, can_reveal is 1 only for an available completed record with a
// matching identity. The native host must still validate the live file and
// presentation before revealing it. All other outcomes forbid reveal.
int32_t aven_download_repository_check_completed_file(
    AvenDownloadRepositoryHandle handle,
    const char* profile_uuid,
    const char* guid,
    const char* canonical_path,
    int32_t observation,
    const char* observed_identity,
    int32_t* can_reveal);

// Additive Library projection. The native caller supplies the current Workspace
// regular-profile allowlist (1..256 UUIDs); UI input is never this authority.
// profile_filter is null for all allowed profiles. before_id is a canonical
// stable record ID returned by this visitor, including capture:<UUID> IDs.
// No paths, source URLs or file identities cross this presentation boundary.
// Bits 0...7 are Open, Reveal, Pause, Resume, Cancel, Copy Link, Hide, Copy
// File. The host must recheck file identity and platform capabilities before
// use.
typedef void (*AvenDownloadLibraryVisitor)(void* context,
                                           const char* profile_uuid,
                                           const char* record_id,
                                           const char* name,
                                           const char* source_host,
                                           const char* kind,
                                           const char* mime,
                                           const char* detail,
                                           double started,
                                           double progress,
                                           int32_t state,
                                           uint32_t flags,
                                           uint32_t actions);
int32_t aven_download_repository_visit_library(
    AvenDownloadRepositoryHandle handle,
    const char* const* profiles,
    uint32_t profile_count,
    const char* profile_filter,
    const char* query,
    const char* kind,
    int32_t state,
    int32_t media_only,
    double before_started,
    const char* before_id,
    int32_t limit,
    void* context,
    AvenDownloadLibraryVisitor visitor);

// Native database-sequence metadata lookup for a currently authorized profile.
// Includes unavailable terminal metadata so a failed file inspection cannot
// turn a completed transfer back into running. Lookup never authorizes a file.
// These strings are never published to the UI. Actions still require current
// Chromium authorization and a held verified-file observation where applicable.
typedef void (*AvenDownloadLibraryRecordVisitor)(void* context,
                                                 const char* name,
                                                 const char* path,
                                                 const char* source,
                                                 const char* mime,
                                                 double started,
                                                 int32_t state,
                                                 uint32_t flags);
int32_t aven_download_repository_library_record(
    AvenDownloadRepositoryHandle handle,
    const char* profile_uuid,
    const char* record_id,
    void* context,
    AvenDownloadLibraryRecordVisitor visitor);
// Optional ABI 1 pair for the native file inspector only. The borrowed
// reference is a lookup hint, never authority to open a file. A rename
// requires a held, freshly inspected original file in the same directory.
// The engine identity remains unchanged. No file on disk is modified.
typedef void (*AvenDownloadFileReferenceVisitor)(void* context,
                                                 const char* engine_name,
                                                 const char* engine_path,
                                                 const char* path,
                                                 const char* identity);
int32_t aven_download_repository_file_reference(
    AvenDownloadRepositoryHandle handle,
    const char* profile_uuid,
    const char* record_id,
    double started,
    void* context,
    AvenDownloadFileReferenceVisitor visitor);
int32_t aven_download_repository_reconcile_rename(
    AvenDownloadRepositoryHandle handle,
    const char* profile_uuid,
    const char* record_id,
    double started,
    const char* expected_path,
    const char* canonical_path,
    const char* name,
    const char* observed_identity);
int32_t aven_download_repository_check_library_file(
    AvenDownloadRepositoryHandle handle,
    const char* profile_uuid,
    const char* record_id,
    const char* canonical_path,
    int32_t observation,
    const char* observed_identity,
    int32_t* permitted);
int32_t aven_download_repository_remove_library_record(
    AvenDownloadRepositoryHandle handle,
    const char* profile_uuid,
    const char* record_id);
// Aven-authored screenshot only: typed capture UUID, complete safe image and
// verified identity. The legacy transfer upsert remains UUID-only.
int32_t aven_download_repository_upsert_capture(
    AvenDownloadRepositoryHandle handle,
    const char* profile_uuid,
    const AvenDownloadRepositorySnapshot* capture);

// Optional ABI 1 capabilities. On OK drain_and_close consumes the handle;
// callers must clear it and never use it again. Any error retains a usable
// owner for retry. BUSY includes readers preventing WAL truncation. The old
// void close retains its original release-only contract.
int32_t aven_download_repository_drain_and_close(
    AvenDownloadRepositoryHandle handle);

// The native provider verifies unchanged default/named-stream bytes and both
// held-file identities before supplying a rebinding. Paths must have the same
// relative suffix inside the admitted canonical profile roots. Roots and paths
// may remain identical across an encrypted mount while identities change.
// No arbitrary path relocation or external file rebinding is permitted.
typedef struct AvenDownloadRepositoryFileRebinding {
  const char* source_path;
  const char* source_identity;
  const char* destination_path;
  const char* destination_identity;
} AvenDownloadRepositoryFileRebinding;

// Both handles must run on the SAME serialized sequence. The host first stops
// profile observers/transfers and drains queued writes, admits the exact
// provider-owned encrypted destination root/database, and retains the verified
// copy lease through retirement. These APIs neither admit paths nor mount a
// volume. There is no plaintext fallback. The destination must be inside that
// encrypted profile; the ordinary shared source remains authoritative until
// Core commits its sealed Workspace. Rebindings can include unused verified
// files; exact path/old-identity matches alone update stored references.
// All raw row fields, captures, unavailable history and search are preserved.
// Copy is idempotent only for identical source/target snapshots and proof. OK
// includes a completed destination truncate checkpoint; BUSY/error after commit
// leaves source authoritative and requires an identical retry before
// Corecommit. A private full-row receipt is retained ONLY in the destination
// database until retirement completes; completion retains only opaque
// identifiers.
int32_t aven_download_repository_copy_profile(
    AvenDownloadRepositoryHandle source,
    AvenDownloadRepositoryHandle destination,
    const char* profile_uuid,
    const char* source_profile_root,
    const char* destination_profile_root,
    const AvenDownloadRepositoryFileRebinding* rebindings,
    uint32_t count);

// Call only AFTER Core commits. Exact source identity/profile/rows and target
// rows must match the durable copy receipt. An ordinary-profile edit does not
// invalidate it. Concurrent private edits refuse retirement. Retirement removes
// only that profile, rebuilds FTS, securely clears current SQLite free cells,
// VACUUMs and truncates WAL; errors remain retriable and forbid unmount. This
// does not erase historical disk blocks, snapshots, backups or external copies.
// No receipt plus no source rows is OK for a fresh encrypted profile; no
// receipt plus any source row refuses deletion. Completed retirement remains OK
// only while the source profile stays empty; new destination history is
// permitted.
int32_t aven_download_repository_retire_profile(
    AvenDownloadRepositoryHandle source,
    AvenDownloadRepositoryHandle destination,
    const char* profile_uuid);

// Remove Protection counterpart, on the same database sequence. The provider
// first copies the entire closed profile into its owned ordinary staging root.
// This requires distinct physical database files, equal original repository
// UUIDs and every original raw download/capture row, including foreign
// profiles. Only verified inside-profile file bindings for profile_uuid are
// changed; external/foreign rows and all other fields remain identical. The
// destination gets a new repository UUID and a durable retry receipt. OK
// includes a completed truncate checkpoint. Source remains authoritative and is
// never retired here. After BOTH handles acknowledge checked close, the
// provider may refresh proof ONLY for AvenDownloads.sqlite/-wal/-shm; all
// non-DB files must still match its prior byte/stream proof. Publish the staged
// profile only before Core's ordinary commit, retaining the source image
// through that commit; errors forbid publish.
int32_t aven_download_repository_rebind_copied_profile(
    AvenDownloadRepositoryHandle source,
    AvenDownloadRepositoryHandle destination,
    const char* profile_uuid,
    const char* source_profile_root,
    const char* destination_profile_root,
    const AvenDownloadRepositoryFileRebinding* rebindings,
    uint32_t count);

// Optional ABI 1 recovery capability. Only after the native host proves its
// owned provider exited and Core withdrew the admitted volume: attempt checked
// sqlite3_close without an explicit cache flush or checkpoint. This makes no
// durability claim; native retains/replays unsaved rows. OK consumes the handle
// and the caller clears it. BUSY/error retains the usable owner for retry after
// active statements retire. Ordinary sealing still requires drain_and_close.
int32_t aven_download_repository_close_unavailable(
    AvenDownloadRepositoryHandle handle);

#ifdef __cplusplus
}
#endif

#endif  // AVEN_DOWNLOAD_REPOSITORY_BRIDGE_H_
