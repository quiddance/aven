"""Exercise Windows enrollment, existing-vault routing and status with inert host peers."""

import unittest

import links_settings_test as peers

WINDOWS = peers.ROOT / "platforms/windows"


class SpaceProtectionTests(unittest.TestCase):
    def test_enrollment_and_existing_credentials(self):
        source = (WINDOWS / "WinUI/SpacesManager.h").read_text()
        bridge = (WINDOWS / "chromium/spaces_manager_bridge.h").read_text()
        auth = bridge.split("struct SpacesManagerAuthentication {", 1)[1].split("};", 1)[0]
        fixture = (
            r"""
#include "platforms/windows/chromium/space_protection_routes.h"
#include <cassert>
#include <string_view>
using namespace aven;
using namespace std::literals;
struct PasswordBox { std::wstring_view value; auto Password() const { return value; } };
struct Column { struct {
"""
            + auth.replace("AVEN_SPACES_BORROWED", "")
            + r"""
} authentication; };
struct Manager {
  bool supports_hardware_auth_ = false, supports_device_auth_ = false;
  static uint64_t AuthenticationNow() { return 10; }
"""
        )
        for signature in (
            "  WindowsSpaceRoutes Routes(",
            "  uint32_t AuthenticationCredential(",
            "  const wchar_t* AuthenticationHint(",
            "  bool CanAuthenticate(",
            "  static uint64_t AuthenticationRetrySeconds(",
        ):
            fixture += peers.method(source, signature) + "\n"
        fixture += r"""
};
int main() {
  for (int bits = 0; bits < 8; ++bits)
    for (int mode = 0; mode < 5; ++mode)
      for (int credential = 0; credential < 4; ++credential)
        assert(WindowsSpaceEnrollment(bits, credential, mode) ==
               ((bits & 1) && mode == 3 && credential == 1));
  Manager m;
  Column c{};
  const PasswordBox input{L"synthetic"};
  const auto route = [&](bool selected = false) {
    return m.AuthenticationCredential(c, selected);
  };
  const auto hint = [&] { return std::wstring_view(m.AuthenticationHint(c, route())); };
  auto& options = c.authentication;
  assert(!route() && !m.CanAuthenticate(c, 1, input));
  options.known = options.password_enabled = true;
  assert(route() == 1 && m.CanAuthenticate(c, 1, input)); // Existing portable vault.
  options.hardware = true;
  assert(!route() && !m.CanAuthenticate(c, 1, input) && hint().find(L"TPM") != hint().npos);
  m.supports_hardware_auth_ = true;
  assert(route() == 1 && !m.CanAuthenticate(c, 1, {}));
  assert(m.CanAuthenticate(c, 1, input) && !m.CanAuthenticate(c, 2, {}));
  options.presence_enabled = true;
  m.supports_device_auth_ = true;
  assert(route() == 2 && m.CanAuthenticate(c, 2, {}) && route(true) == 1);
  options.presence_retry_until = 11;
  assert(!m.CanAuthenticate(c, 2, {}) && route() == 2);
  options.presence_retry_until = 10;
  assert(m.CanAuthenticate(c, 2, {}));
  m.supports_device_auth_ = false;
  assert(!route() && !m.CanAuthenticate(c, 2, {}) && route(true) == 1);
  assert(m.CanAuthenticate(c, route(true), input) && m.Routes(c).choose_password);
  assert(hint().find(L"Select") != hint().npos);
  options.password_enabled = false;
  assert(!route() && !route(true) && !m.Routes(c).choose_password);
  assert(hint().find(L"no password fallback") != hint().npos);
  m.supports_device_auth_ = true;
  assert(route() == 2 && !m.CanAuthenticate(c, 1, input));
  m.supports_hardware_auth_ = false;
  assert(route() == 2 && m.CanAuthenticate(c, 2, {})); // Independent presence key.
  options.password_enabled = true;
  assert(route() == 2 && !route(true) && !m.CanAuthenticate(c, 1, input));
  assert(!m.Routes(c).ShowPasswordChoice(false) && m.Routes(c).ShowPasswordChoice(true));
  options.fallback_required = true;
  assert(!route() && !route(true) && !m.CanAuthenticate(c, 2, {}));
  m.supports_hardware_auth_ = true;
  assert(route() == 1 && !m.CanAuthenticate(c, 2, {}));
  options.password_retry_until = 11;
  assert(!m.CanAuthenticate(c, 1, input));
  options.password_retry_until = 0;
  assert(m.CanAuthenticate(c, 1, input));
  options.recovery_required = true;
  assert(!route() && !m.CanAuthenticate(c, 1, input) && !m.CanAuthenticate(c, 2, {}));
  options.known = false;
  options.error = L"Recovery needed";
  assert(hint() == L"Recovery needed"sv);
}
"""
        peers.LinksSettingsTests.compile_run(self, fixture)

    def test_status_distinguishes_denied_cancelled_unavailable_and_recovery(self):
        vault = (WINDOWS / "chromium/vault.h").read_text()
        start = vault.index("inline std::u16string WindowsVault::FailureMessage")
        end = vault.index("\n}", start) + 2
        fixture = (
            r"""
#include <cassert>
#include <string>
using namespace std::literals;
enum { CUSTOS_AUTHENTICATION, CUSTOS_BUSY, CUSTOS_CANCELLED, CUSTOS_RATE_LIMITED,
       CUSTOS_FALLBACK_REQUIRED, CUSTOS_HARDWARE_LOCKOUT, CUSTOS_RETRY_STATE_UNAVAILABLE,
       CUSTOS_UNAVAILABLE, CUSTOS_UNSUPPORTED_VERSION, CUSTOS_IDENTITY_ERROR };
struct WindowsVault { static std::u16string FailureMessage(uint32_t, uint32_t); };
"""
            + vault[start:end]
            + r"""
int main() {
  const auto message = [](auto result) { return WindowsVault::FailureMessage(result, 2); };
  assert(message(CUSTOS_AUTHENTICATION).find(u"could not verify") != std::u16string::npos);
  assert(message(CUSTOS_CANCELLED).find(u"cancelled") != std::u16string::npos);
  assert(message(CUSTOS_UNAVAILABLE).find(u"sign-in") != std::u16string::npos);
  const auto password = [](auto result) { return WindowsVault::FailureMessage(result, 1); };
  assert(password(CUSTOS_UNAVAILABLE).find(u"Windows Security") != std::u16string::npos);
  assert(password(CUSTOS_HARDWARE_LOCKOUT).find(u"TPM") != std::u16string::npos);
  assert(message(CUSTOS_RETRY_STATE_UNAVAILABLE).find(u"recovery key") != std::u16string::npos);
}
"""
        )
        peers.LinksSettingsTests.compile_run(self, fixture)

    def test_enrollment_is_checked_again_on_worker(self):
        native = (WINDOWS / "chromium/spaces_manager_native.h").read_text()
        vault = (WINDOWS / "chromium/vault.h").read_text()
        admission = peers.method(
            native[native.index("bool BeginNativeSpacesAuthentication(") :],
            "  if (enrollment &&",
        )
        worker = peers.method(
            vault[vault.index("inline bool WindowsVault::Start(") : vault.index("  root_ = root.value();")],
            "  if (create &&",
        )
        fixture = (
            r"""
#include "platforms/windows/chromium/space_protection_routes.h"
#include <cassert>
#include <string>
using namespace aven;
namespace custos::windows {
struct HardwareKeys {
  static inline uint8_t current = 0;
  static uint8_t Capabilities() { return current; }
};
}
enum class SpacesManagerProtectionMethod { kPassword, kDeviceOwner };
struct Request {
  SpacesManagerProtectionMethod method;
  uint32_t credential, protection_mode;
};
struct Storage { uint8_t hardware_capabilities; };
struct State { Storage* storage; std::wstring error; };
void PublishNativeSpaces() {}
bool Dispatch(State& native_spaces_, Request request, bool enrollment) {
"""
            + admission
            + r"""
  return true;
}
constexpr uint32_t CUSTOS_UNAVAILABLE = 5;
void CustosError(uint32_t result, uint32_t) { assert(result == CUSTOS_UNAVAILABLE); }
struct Auth { uint32_t credential, mode; };
bool Start(Auth authentication, bool create) {
  uint32_t result = 0;
"""
            + worker
            + r"""
  return true;
}
int main() {
  Storage storage{5};
  State state{&storage, {}};
  using Method = SpacesManagerProtectionMethod;
  assert(!Dispatch(state, {Method::kDeviceOwner, 2, 2}, true));
  assert(!Dispatch(state, {Method::kDeviceOwner, 1, 3}, true));
  assert(Dispatch(state, {Method::kPassword, 1, 3}, true));
  assert(!Start({1, 3}, true)); // Provider disappeared since dispatch.
  custos::windows::HardwareKeys::current = 5;
  assert(Start({1, 3}, true) && !Start({2, 2}, true));
  state.storage = nullptr;
  assert(!Dispatch(state, {Method::kPassword, 1, 3}, true));
  assert(Dispatch(state, {Method::kDeviceOwner, 2, 2}, false));
  assert(Start({2, 2}, false)); // Existing vault still goes to SDK verification.
}
"""
        )
        peers.LinksSettingsTests.compile_run(self, fixture)
