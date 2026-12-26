#include "pairing_input.h"

bool aven_kit_pairing_code(const uint8_t* bytes, size_t size) {
  return AvenPairingCode(bytes, size);
}

bool aven_kit_pairing_invitation(const uint8_t* bytes, size_t size) {
  return AvenPairingInvitation(bytes, size);
}
