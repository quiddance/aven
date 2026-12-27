#ifndef AVEN_WINDOWS_CHROMIUM_SPACE_PROTECTION_ROUTES_H_
#define AVEN_WINDOWS_CHROMIUM_SPACE_PROTECTION_ROUTES_H_

#include <cstdint>

namespace aven {

// The bundled Windows Custos adapter qualifies TPM-bound passwords for
// enrollment. Its conditional Passport capability alone does not qualify
// new Windows Hello credentials. Mode 3 here always uses PrepareHardware.
constexpr bool WindowsSpaceEnrollment(uint8_t capabilities,
                                      uint32_t credential,
                                      uint32_t mode) {
  return (capabilities & 1) && credential == 1 && mode == 3;
}

// Existing SDK policy hints control presentation only. Both unlock and fresh
// proof still have to succeed in the original vault with the chosen route.
struct WindowsSpaceRoutes {
  bool password;
  bool hello;
  bool choose_password;

  constexpr uint32_t Credential(bool password_selected) const {
    if (choose_password) {
      if (password_selected)
        return password ? 1 : 0;
      return hello ? 2 : 0;
    }
    return password ? 1 : hello ? 2 : 0;
  }

  constexpr bool ShowPasswordChoice(bool selected) const {
    // A selected fallback may become unavailable. Allow the owner to
    // explicitly return to Hello without offering a missing password route.
    return choose_password && (password || (selected && hello));
  }
};

constexpr WindowsSpaceRoutes WindowsEnrolledRoutes(bool hardware_bound,
                                                   bool has_device_key,
                                                   bool has_presence,
                                                   bool password_enrolled,
                                                   bool presence_enrolled,
                                                   bool password_required) {
  if (!hardware_bound)
    return {password_enrolled, false, false};
  // Custos v3 uses independent keys. A missing password provider does
  // not disqualify an already enrolled presence key or vice versa.
  const bool optional_presence = presence_enrolled && !password_required;
  return {password_enrolled && has_device_key,
          optional_presence && has_presence,
          optional_presence && password_enrolled};
}

}  // namespace aven

#endif
