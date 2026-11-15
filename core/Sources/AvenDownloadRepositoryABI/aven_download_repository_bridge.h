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

#ifdef __cplusplus
}
#endif

#endif  // AVEN_DOWNLOAD_REPOSITORY_BRIDGE_H_
