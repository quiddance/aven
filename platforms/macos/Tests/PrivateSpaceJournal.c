// Exercise the Custos ABI exported by AvenUI. Never link a separate Custos
// library here: that could hide the archive selection regression in QUI-502.
#include "custos.h"

#include <dlfcn.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#define CHECK(condition)                                                     \
  do {                                                                       \
    if (!(condition)) {                                                      \
      fprintf(stderr, "Private Space regression at line %d: %s\n", __LINE__, \
              #condition);                                                   \
      exit(EXIT_FAILURE);                                                    \
    }                                                                        \
  } while (0)

// Only the OS boundaries are simulated. No disk image, Keychain or UI.
typedef struct {
  CustosJournal* journal;
  uint8_t slot[16], key[32], volume_key[32];
  unsigned key_reads;
  bool enrolled, created, mounted, allow_open;
} Fixture;

static uint32_t copy_result(uint32_t status,
                            CustosBuffer* bytes,
                            uint8_t* out,
                            size_t capacity,
                            size_t* written) {
  *written = 0;
  if (status == CUSTOS_OK) {
    CHECK(bytes->len <= capacity && bytes->len > 0);
    memcpy(out, bytes->data, bytes->len);
    *written = bytes->len;
  }
  custos_buffer_free(bytes);
  return status;
}

static uint32_t read_record(void* raw,
                            uint32_t previous,
                            uint8_t* out,
                            size_t capacity,
                            size_t* written) {
  CustosBuffer bytes = {0};
  uint32_t status =
      custos_journal_read(((Fixture*)raw)->journal, previous, &bytes);
  return copy_result(status, &bytes, out, capacity, written);
}

static uint32_t commit(void* raw,
                       const uint8_t* old,
                       size_t old_len,
                       const uint8_t* next,
                       size_t len) {
  return custos_journal_cas(((Fixture*)raw)->journal, old, old_len, next, len);
}

static uint32_t read_retry(void* raw,
                           const uint8_t* epoch,
                           uint8_t* out,
                           size_t capacity,
                           size_t* written) {
  CustosBuffer bytes = {0};
  uint32_t status = custos_retry_read(((Fixture*)raw)->journal, epoch, &bytes);
  return copy_result(status, &bytes, out, capacity, written);
}

static uint32_t commit_retry(void* raw,
                             const uint8_t* epoch,
                             const uint8_t* old,
                             size_t old_len,
                             const uint8_t* next,
                             size_t len) {
  return custos_retry_cas(((Fixture*)raw)->journal, epoch, old, old_len, next,
                          len);
}

static uint32_t device(void* raw,
                       uint32_t op,
                       uint32_t policy,
                       const uint8_t* id,
                       uint8_t* key) {
  Fixture* f = raw;
  if (op == 3) {
    key[0] = 7;  // Device, biometrics and user presence available.
  } else if (op == 2) {
    CHECK(!f->enrolled && policy == 3);
    memcpy(f->slot, id, sizeof(f->slot));
    memcpy(f->key, key, sizeof(f->key));
    f->enrolled = true;
  } else {
    CHECK(op == 1 && f->enrolled && policy == 3);
    CHECK(!memcmp(id, f->slot, sizeof(f->slot)));
    f->key_reads++;
    memcpy(key, f->key, sizeof(f->key));
  }
  return CUSTOS_OK;
}

static uint32_t volume(void* raw,
                       uint32_t op,
                       const uint8_t* id,
                       const uint8_t* record,
                       size_t record_len,
                       const uint8_t* key,
                       size_t key_len,
                       uint8_t* out,
                       size_t capacity,
                       size_t* written) {
  Fixture* f = raw;
  const char path[] = "/synthetic/private-space";
  *written = 0;
  switch (op) {
    case CUSTOS_BACKEND_ACQUIRE:
    case CUSTOS_BACKEND_RELEASE:
      break;
    case CUSTOS_BACKEND_CREATE:
      CHECK(!f->created && key_len == sizeof(f->volume_key));
      memcpy(f->volume_key, key, key_len);
      f->created = true;
      break;
    case CUSTOS_BACKEND_RECOVER:
    case CUSTOS_BACKEND_OPEN:
      CHECK(f->created && key_len == sizeof(f->volume_key));
      CHECK(!memcmp(key, f->volume_key, key_len));
      if (op == CUSTOS_BACKEND_OPEN) {
        CHECK(f->allow_open && capacity >= sizeof(path) - 1);
        memcpy(out, path, sizeof(path) - 1);
        *written = sizeof(path) - 1;
        f->mounted = true;
      }
      break;
    case CUSTOS_BACKEND_SEAL:
      f->mounted = false;
      break;
    default:
      return CUSTOS_UNAVAILABLE;
  }
  return CUSTOS_OK;
}

int main(int argc, char** argv) {
  CHECK(argc == 3);
  Dl_info image;
  struct stat expected, actual;
  CHECK(dladdr((void*)custos_journal_open, &image));
  CHECK(!stat(argv[1], &expected) && !stat(image.dli_fname, &actual));
  CHECK(expected.st_dev == actual.st_dev && expected.st_ino == actual.st_ino);
  CHECK(custos_abi_version() == 1);
  CHECK(custos_has_sqlite() == 1);

  Fixture f = {0};
  const uint8_t id[16] = {1};
  const uint8_t* path = (const uint8_t*)argv[2];
  const size_t len = strlen(argv[2]);
  CustosCallbacks io = {1, &f, read_record, commit, volume, NULL};
  CustosHardwareCallbacks hw = {1, &f, device, read_retry, commit_retry};
  CustosHardwareRequest request = {
      .mode = 2,      // Device only, no password fallback.
      .presence = 3,  // Mac user presence.
      .failures_before_fallback = 3,
      .initial_delay_seconds = 1,
      .maximum_delay_seconds = 300,
      .now_seconds = 100,
  };
  CustosPrepared* prepared = NULL;
  CustosVault* vault = NULL;
  CustosBuffer kit = {0}, returned_id = {0};
  CHECK(!custos_journal_open(path, len, &f.journal));
  CHECK(!custos_prepare_hardware(id, &request, NULL, 0, &hw, &prepared));
  CHECK(!custos_prepared_export(prepared, &kit, &returned_id));
  CHECK(!custos_create(prepared, kit.data, kit.len, &io, &vault));
  custos_prepared_free(prepared);
  custos_buffer_free(&kit);
  custos_buffer_free(&returned_id);
  custos_vault_free(vault);
  custos_journal_free(f.journal);
  vault = NULL;
  f.journal = NULL;

  // Recreate both handles. Displaying the lock screen must offer device
  // authentication without reading a protected key or opening the volume.
  f.key_reads = 0;
  CHECK(!custos_journal_open(path, len, &f.journal));
  CHECK(!custos_load(id, &io, &vault));
  CHECK(custos_uses_hardware_authentication(vault) == 1);
  CustosHardwareAvailability state = {0};
  CHECK(!custos_hardware_availability(vault, &hw, 101, &state));
  CHECK(state.mode == request.mode && state.presence == request.presence);
  CHECK(state.presence_enabled && !state.password_enabled);
  CHECK(!state.fallback_required && !state.presence_retry_after_seconds);
  CHECK(!f.key_reads && !f.mounted);

  f.allow_open = true;
  request.operation = 9;   // Recover and unlock after restart.
  request.credential = 2;  // Explicit device authentication.
  request.now_seconds = 102;
  CustosBuffer result = {0};
  CHECK(!custos_hardware_command(vault, &hw, &request, NULL, 0, NULL, 0,
                                 &result));
  CHECK(f.key_reads && f.mounted && custos_status(vault) == CUSTOS_UNLOCKED);
  custos_buffer_free(&result);
  CHECK(!custos_command(vault, CUSTOS_BEGIN_LOCK, NULL, 0, NULL, 0, &result));
  CHECK(!custos_command(vault, CUSTOS_FINISH_LOCK, NULL, 0, NULL, 0, &result));
  CHECK(!f.mounted && custos_status(vault) == CUSTOS_LOCKED);
  custos_vault_free(vault);
  custos_journal_free(f.journal);
  memset_s(&f, sizeof(f), 0, sizeof(f));
  puts(
      "Private Space journal reopen, device availability, simulated unlock and "
      "lock passed.");
  return 0;
}
