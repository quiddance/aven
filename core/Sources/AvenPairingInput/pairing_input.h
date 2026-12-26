#ifndef AVEN_CORE_SOURCES_AVENPAIRINGINPUT_PAIRING_INPUT_H_
#define AVEN_CORE_SOURCES_AVENPAIRINGINPUT_PAIRING_INPUT_H_

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

// Aven input shape only. The provider verifies origin, session and expiry.
#define AVEN_PAIRING_SCHEME "aven"

static inline bool AvenPairingDigits(const uint8_t* bytes, size_t size) {
  if (!bytes || !size) {
    return false;
  }
  for (size_t i = 0; i < size; ++i) {
    if (bytes[i] < '0' || bytes[i] > '9') {
      return false;
    }
  }
  return true;
}

static inline bool AvenPairingCode(const uint8_t* bytes, size_t size) {
  return size == 8 && AvenPairingDigits(bytes, size);
}

static inline bool AvenPairingInvitation(const uint8_t* bytes, size_t size) {
  static const char prefix[] = AVEN_PAIRING_SCHEME "://pair/v1#";
  const size_t start = sizeof(prefix) - 1;
  if (!bytes || size > 512 || size <= start) {
    return false;
  }
  for (size_t i = 0; i < start; ++i) {
    if (bytes[i] != (uint8_t)prefix[i]) {
      return false;
    }
  }
  size_t field_start = start;
  for (int field = 0; field < 2; ++field) {
    size_t end = field_start;
    while (end < size && bytes[end] != '.') {
      const uint8_t c = bytes[end++];
      if (!(('a' <= c && c <= 'z') || ('A' <= c && c <= 'Z') ||
            ('0' <= c && c <= '9') || c == '-' || c == '_')) {
        return false;
      }
    }
    if (end == size || end == field_start ||
        (field == 1 && end - field_start != 43)) {
      return false;
    }
    field_start = end + 1;
  }
  return AvenPairingDigits(bytes + field_start, size - field_start);
}

#endif  // AVEN_CORE_SOURCES_AVENPAIRINGINPUT_PAIRING_INPUT_H_
